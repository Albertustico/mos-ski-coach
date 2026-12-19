import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs'
import { connect } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, before, test } from 'node:test'
import * as b from './bridge.mjs'

const root = mkdtempSync(join(tmpdir(), 'mos-bridge-')), project = join(root, 'game')
process.env.MOS_BRIDGE_HOME = join(root, 'home')
let server, port, code, key
before(async () => {
  mkdirSync(project)
  code = b.newCode(); key = b.keyFrom(code)
  b.store({ port: 0, devices: { iPhone: { key: key.toString('base64'), created: '' } }, projects: { Game: project } })
  server = await b.serve(0, '127.0.0.1'); port = server.address().port
})
after(() => { server.close(); rmSync(root, { recursive: true, force: true }) })

function raw(frame) {
  return new Promise(ok => {
    const s = connect(port, '127.0.0.1'), parts = []
    s.on('data', d => parts.push(d)); s.on('error', () => {}); s.on('close', () => ok(Buffer.concat(parts)))
    const h = Buffer.alloc(4); h.writeUInt32BE(frame.length); s.write(Buffer.concat([h, frame]))
  })
}
const frame = (q, k = key) => Buffer.concat([b.tagOf(k), b.seal(Buffer.from(JSON.stringify(q)), k, 'mos-bridge-1 request')])
async function ask(q) {
  q = { id: randomUUID(), time: Date.now(), ...q }
  const a = await raw(frame(q))
  assert.equal(a.readUInt32BE(0), a.length - 4)
  return JSON.parse(b.open(a.subarray(4), key, 'mos-bridge-1 response ' + q.id).toString())
}
const order = (o = {}) => ({ id: randomUUID(), project: 'Game', title: 'Neue Karte', text: 'Eine Höhle mit Kristallen', tags: ['level'], priority: 2, created: '2026-12-19T10:00:00Z', ...o })

test('the key from a code is stable and ignores dashes and case', () => {
  assert.equal(code.length, 26)
  assert.deepEqual(b.keyFrom(code.match(/.{1,4}/g).join('-').toLowerCase()), key)
  assert.throws(() => b.keyFrom('ABC'))
  // the same value is checked in ios/MosTests
  assert.equal(b.keyFrom('ABCDEFGHJKMNPQRSTVWXYZ0123').toString('hex'), b.keyFrom('abcd-efgh-jkmn-pqrs-tvwx-yz01-23').toString('hex'))
})
test('hello tells the allowed projects without their folders', async () => {
  const r = await ask({ type: 'hello' })
  assert.equal(r.ok, true); assert.deepEqual(r.projects.map(p => p.name), ['Game'])
  assert.ok(!JSON.stringify(r).includes('mos-bridge-'))
})
test('an order becomes one file, also when it is sent twice', async () => {
  const o = order()
  assert.equal((await ask({ type: 'order', order: o })).ok, true)
  assert.equal((await ask({ type: 'order', order: o })).ok, true)
  const files = readdirSync(join(project, '.mos', 'inbox')).filter(f => f.startsWith(o.id))
  assert.equal(files.length, 1)
  assert.match(readFileSync(join(project, '.mos', 'inbox', files[0]), 'utf8'), /Höhle mit Kristallen/)
})
test('other projects and paths as names are refused', async () => {
  for (const p of ['Other', '../game', '__proto__', 'constructor']) assert.equal((await ask({ type: 'order', order: order({ project: p }) })).ok, false)
  assert.equal((await ask({ type: 'order', order: order({ id: '../../x' }) })).ok, false)
  assert.equal((await ask({ type: 'run', command: 'calc' })).ok, false)
})
test('a title cannot add lines to the head of the file', async () => {
  const o = order({ title: 'x\n---\nid: fake' })
  await ask({ type: 'order', order: o })
  const t = readFileSync(join(project, '.mos', 'inbox', o.id + '.md'), 'utf8')
  assert.equal(t.split('\n').filter(l => l === '---').length, 2)
})
test('reports change the state of an order and come once', async () => {
  const o = order(); await ask({ type: 'order', order: o })
  b.addReport(b.load(), { project: 'Game', title: 'Build rot', status: 'failed', kind: 'build', order: o.id, text: 'Fehler in Zeile 3' })
  const r = await ask({ type: 'sync', since: 0 })
  assert.equal(r.states.find(s => s.id === o.id).state, 'failed')
  const last = r.reports.at(-1); assert.equal(last.title, 'Build rot')
  assert.equal((await ask({ type: 'sync', since: last.time })).reports.length, 0)
  assert.throws(() => b.addReport(b.load(), { project: 'Game', title: 'x', status: 'geheim' }))
})
test('wrong key, old and repeated requests get no answer', async () => {
  const q = { id: randomUUID(), time: Date.now(), type: 'hello' }
  assert.equal((await raw(frame(q, b.keyFrom(b.newCode())))).length, 0)
  assert.equal((await raw(frame({ ...q, time: Date.now() - 3_600_000 }))).length, 0)
  const f = frame(q)
  assert.ok((await raw(f)).length > 0); assert.equal((await raw(f)).length, 0)
  const g = frame({ ...q, id: randomUUID() }); g[30] ^= 1
  assert.equal((await raw(g)).length, 0)
})
test('only private addresses may connect', () => {
  for (const a of ['127.0.0.1', '::1', '192.168.1.5', '10.0.0.2', '172.20.0.1', '::ffff:192.168.0.9', 'fe80::1', '100.100.1.1']) assert.ok(b.isPrivate(a), a)
  for (const a of ['8.8.8.8', '172.32.0.1', '192.169.0.1', '2001:db8::1', '100.128.0.1']) assert.ok(!b.isPrivate(a), a)
})
