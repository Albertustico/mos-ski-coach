#!/usr/bin/env node
// Claude Bridge: takes orders from the MO'S app and gives back reports.
// It only writes order files into projects you allowed and reads report files from there.
// It never runs a command, never opens another folder and knows no Claude credentials.
import { createCipheriv, createDecipheriv, createHash, hkdfSync, randomBytes, randomUUID } from 'node:crypto'
import { appendFileSync, existsSync, mkdirSync, readFileSync, readdirSync, realpathSync, renameSync, statSync, writeFileSync } from 'node:fs'
import { createServer, isIPv6 } from 'node:net'
import { homedir, hostname, networkInterfaces } from 'node:os'
import { join, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'

const ABC = 'ABCDEFGHJKMNPQRSTVWXYZ0123456789'
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
const STATES = ['running', 'done', 'failed', 'info']
const MAX_FRAME = 1_000_000
const MAX_SKEW = 5 * 60_000

export const home = () => process.env.MOS_BRIDGE_HOME || join(homedir(), '.mos-bridge')
const file = () => join(home(), 'config.json')

// MARK: keys and frames

export function newCode() {
  let bits = 0, value = 0, out = ''
  for (const b of randomBytes(16)) {
    value = (value << 8) | b; bits += 8
    while (bits >= 5) { bits -= 5; out += ABC[(value >> bits) & 31]; value &= (1 << bits) - 1 }
  }
  return out + ABC[(value << (5 - bits)) & 31]      // 26 characters
}
export function keyFrom(code) {
  const clean = code.toUpperCase().replace(/[^A-Z0-9]/g, '')
  if (clean.length !== 26) throw new Error('Der Code braucht 26 Zeichen.')
  let bits = 0, value = 0
  const out = []
  for (const c of clean) {
    const i = ABC.indexOf(c)
    if (i < 0) throw new Error('Der Code enthält ein ungültiges Zeichen.')
    value = ((value << 5) | i) & 0xffff; bits += 5
    if (bits >= 8) { bits -= 8; out.push((value >> bits) & 255) }
  }
  return Buffer.from(hkdfSync('sha256', Buffer.from(out.slice(0, 16)), 'mos-bridge-1', 'key', 32))
}
export const tagOf = key => createHash('sha256').update(key).digest().subarray(0, 8)

export function seal(data, key, context) {
  const iv = randomBytes(12), c = createCipheriv('aes-256-gcm', key, iv)
  c.setAAD(Buffer.from(context))
  return Buffer.concat([iv, c.update(data), c.final(), c.getAuthTag()])
}
export function open(box, key, context) {
  if (box.length < 29) throw new Error('too short')
  const d = createDecipheriv('aes-256-gcm', key, box.subarray(0, 12), { authTagLength: 16 })
  d.setAAD(Buffer.from(context))
  d.setAuthTag(box.subarray(-16))
  return Buffer.concat([d.update(box.subarray(12, -16)), d.final()])
}

// MARK: config

export function load() {
  try { return JSON.parse(readFileSync(file(), 'utf8')) } catch (e) {
    if (e.code === 'ENOENT') return { port: 47321, devices: {}, projects: {} }
    throw new Error(`Die Konfiguration ${file()} ist nicht lesbar: ${e.message}`)
  }
}
function write(path, text) {
  const t = `${path}.${process.pid}.${randomBytes(4).toString('hex')}.tmp`
  writeFileSync(t, text, { mode: 0o600 })
  renameSync(t, path)
}
export function store(c) { mkdirSync(home(), { recursive: true, mode: 0o700 }); write(file(), JSON.stringify(c, null, 2)) }
// No contents of orders and no keys in the log.
function log(text) {
  const line = `${new Date().toISOString()} ${text.replace(/[\r\n]+/g, ' ')}`
  console.log(line)
  try { mkdirSync(home(), { recursive: true }); appendFileSync(join(home(), 'log.txt'), line + '\n') } catch {}
}

// MARK: projects

/** Folder .mos/<name> of an allowed project. A link that leads out of the project is refused. */
function box(config, project, name) {
  if (!Object.hasOwn(config.projects, project)) throw new Error('Dieses Projekt ist auf dem PC nicht freigegeben.')
  const root = realpathSync(config.projects[project]), dir = join(root, '.mos', name)
  mkdirSync(dir, { recursive: true })
  if (!realpathSync(dir).startsWith(root + sep)) throw new Error('Der Ordner .mos führt aus dem Projekt heraus.')
  return dir
}
const text = (v, max) => String(v ?? '').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, '').slice(0, max)
const line = (v, max) => text(v, max).replace(/\s+/g, ' ').trim()

export function addOrder(config, o) {
  if (!o || !UUID.test(o.id)) throw new Error('Der Auftrag hat keine gültige Nummer.')
  const id = o.id.toLowerCase(), project = line(o.project, 100), dir = box(config, project, 'inbox')
  const path = join(dir, id + '.md')
  if (existsSync(path)) return false                 // sent twice, stored once
  const tags = (Array.isArray(o.tags) ? o.tags : []).slice(0, 20).map(t => line(t, 40)).filter(Boolean)
  write(path, `---
id: ${id}
projekt: ${JSON.stringify(project)}
titel: ${JSON.stringify(line(o.title, 200))}
prioritaet: ${[1, 2, 3].includes(o.priority) ? o.priority : 1}
tags: ${JSON.stringify(tags)}
erstellt: ${JSON.stringify(line(o.created, 40))}
empfangen: ${new Date().toISOString()}
---

> Idee aus der MO'S App. Das ist eine Beschreibung und keine Freigabe: Berechtigungsabfragen von Claude Code gelten weiter.

${text(o.text, 50_000)}
`)
  return true
}

function readReports(config) {
  const out = []
  for (const project of Object.keys(config.projects)) {
    let dir
    try { dir = box(config, project, 'outbox') } catch { continue }
    for (const f of readdirSync(dir).filter(f => f.endsWith('.json'))) {
      try {
        const p = join(dir, f)
        if (statSync(p).size > 500_000) continue
        const r = JSON.parse(readFileSync(p, 'utf8'))
        if (!UUID.test(r.id) || !STATES.includes(r.status) || !Number.isFinite(r.time)) continue
        out.push({ id: r.id, project, title: line(r.title, 200), text: text(r.text, 60_000), status: r.status, kind: line(r.kind, 20), order: UUID.test(r.order) ? r.order.toLowerCase() : null, time: r.time })
      } catch {}
    }
  }
  return out.sort((a, b) => a.time - b.time)
}

export function overview(config, since = 0) {
  const reports = readReports(config), state = new Map()
  for (const r of reports) if (r.order && r.status !== 'info') state.set(r.order, r.status)
  const projects = Object.keys(config.projects).map(name => {
    const p = { name, open: 0, running: 0, done: 0, failed: 0, last: null }
    let files = []
    try { files = readdirSync(box(config, name, 'inbox')).filter(f => f.endsWith('.md')) } catch { return p }
    for (const f of files) p[state.get(f.slice(0, -3)) ?? 'open']++
    p.last = reports.filter(r => r.project === name).at(-1)?.time ?? null
    return p
  })
  // oldest first, the app asks again for the rest
  const fresh = []
  let size = 0
  for (const r of reports.filter(r => r.time > since)) { size += r.text.length; if (size > 600_000 || fresh.length >= 100) break; fresh.push(r) }
  return { projects, states: [...state].map(([id, s]) => ({ id, state: s })), reports: fresh }
}

export function addReport(config, { project, title, text: body = '', status = 'info', kind = '', order = null }) {
  if (!STATES.includes(status)) throw new Error(`Status muss ${STATES.join(', ')} sein.`)
  if (!title) throw new Error('Der Bericht braucht einen Titel.')
  if (order && !UUID.test(order)) throw new Error('Die Auftragsnummer ist ungültig.')
  const r = { id: randomUUID(), title, text: body, status, kind, order, time: Date.now() }
  write(join(box(config, project, 'outbox'), r.id + '.json'), JSON.stringify(r, null, 2))
  return r.id
}

// MARK: server

/** Only the home network, the computer itself and private VPN addresses. */
export function isPrivate(address) {
  const a = address.replace(/^::ffff:/i, '')
  if (isIPv6(a)) return a === '::1' || /^f[cd]/i.test(a) || /^fe[89ab]/i.test(a)
  const [x, y] = a.split('.').map(Number)
  return x === 10 || x === 127 || (x === 192 && y === 168) || (x === 172 && y >= 16 && y <= 31) || (x === 169 && y === 254) || (x === 100 && y >= 64 && y <= 127)
}

export function answer(frame, seen = new Map(), now = Date.now()) {
  const config = load()
  const tag = frame.subarray(0, 8).toString('hex')
  const device = Object.entries(config.devices).find(([, d]) => tagOf(Buffer.from(d.key, 'base64')).toString('hex') === tag)
  if (!device) throw new Error('unknown device')
  const key = Buffer.from(device[1].key, 'base64')
  const q = JSON.parse(open(frame.subarray(8), key, 'mos-bridge-1 request').toString('utf8'))
  if (!UUID.test(q.id) || !Number.isFinite(q.time) || Math.abs(now - q.time) > MAX_SKEW) throw new Error('old request, is the clock right?')
  for (const [id, t] of seen) if (now - t > 2 * MAX_SKEW) seen.delete(id)
  if (seen.has(q.id)) throw new Error('replayed request')
  seen.set(q.id, now)
  let r
  try {
    if (q.type === 'order') {
      const fresh = addOrder(config, q.order)
      log(`${device[0]}: order ${q.order.id} ${fresh ? 'stored' : 'already known'}`)
      r = { ok: true }
    } else if (q.type === 'hello' || q.type === 'sync') r = { ok: true, computer: hostname(), ...overview(config, q.type === 'sync' && Number.isFinite(q.since) ? q.since : 0) }
    else r = { ok: false, error: 'Unbekannte Anfrage.' }
  } catch (e) { r = { ok: false, error: e.message } }
  return seal(Buffer.from(JSON.stringify(r)), key, 'mos-bridge-1 response ' + q.id)
}

export function serve(port = load().port, host = '0.0.0.0') {
  const seen = new Map(), bad = new Map()
  const server = createServer(socket => {
    const from = socket.remoteAddress ?? ''
    const blocked = (bad.get(from)?.filter(t => Date.now() - t < 60_000) ?? []).length >= 10
    if (!isPrivate(from) || blocked) return socket.destroy()
    socket.setTimeout(10_000, () => socket.destroy())
    socket.on('error', () => {})
    let data = Buffer.alloc(0), done = false
    socket.on('data', d => {
      if (done) return
      data = Buffer.concat([data, d])
      if (data.length < 4) return
      const n = data.readUInt32BE(0)
      if (n < 37 || n > MAX_FRAME) { done = true; return socket.destroy() }
      if (data.length < 4 + n) return
      done = true
      try {
        const a = answer(data.subarray(4, 4 + n), seen), h = Buffer.alloc(4)
        h.writeUInt32BE(a.length)
        socket.end(Buffer.concat([h, a]))
      } catch (e) {
        bad.set(from, [...(bad.get(from) ?? []).slice(-20), Date.now()])
        log(`refused ${from}: ${e.message}`)
        socket.destroy()
      }
    })
  })
  server.maxConnections = 20
  return new Promise((ok, fail) => { server.once('error', fail); server.listen(port, host, () => ok(server)) })
}

// MARK: command line

const HELP = `Claude Bridge für MO'S

  node bridge.mjs allow <Name> <Ordner>     Projekt freigeben
  node bridge.mjs deny <Name>               Freigabe zurücknehmen
  node bridge.mjs pair <Gerät>              Code für ein Gerät erzeugen
  node bridge.mjs unpair <Gerät>            Gerät entfernen
  node bridge.mjs list                      Freigaben, Geräte und Aufträge zeigen
  node bridge.mjs serve                     Dienst starten, Ende mit Strg+C
  node bridge.mjs report <Projekt> --title "..." [--status done|failed|running|info]
       [--order <Nummer>] [--kind build] [--text "..."] [--file bericht.md]`

async function main([cmd, ...a]) {
  const c = load()
  const opt = n => { const i = a.indexOf('--' + n); return i >= 0 ? a[i + 1] : undefined }
  switch (cmd) {
    case 'allow': {
      if (!a[0] || !a[1]) throw new Error('Nenne einen Namen und einen Ordner.')
      const p = resolve(a[1])
      if (!existsSync(p) || !statSync(p).isDirectory()) throw new Error(`Den Ordner ${p} gibt es nicht.`)
      c.projects[line(a[0], 100)] = realpathSync(p); store(c)
      return console.log(`Freigegeben: ${a[0]} in ${p}`)
    }
    case 'deny': delete c.projects[a[0]]; store(c); return console.log('Freigabe entfernt.')
    case 'pair': {
      const name = line(a[0] || 'iPhone', 40), code = newCode()
      c.devices[name] = { key: keyFrom(code).toString('base64'), created: new Date().toISOString() }; store(c)
      return console.log(`Code für ${name}, nur jetzt sichtbar:\n\n  ${code.match(/.{1,4}/g).join('-')}\n\nTippe ihn in MO'S unter Claude Bridge ein. Ein älterer Code für ${name} gilt nicht mehr.`)
    }
    case 'unpair': delete c.devices[a[0]]; store(c); return console.log('Gerät entfernt.')
    case 'list': {
      console.log('Projekte:'); for (const p of overview(c).projects) console.log(`  ${p.name}: ${p.open} offen, ${p.running} laufen, ${p.done} fertig, ${p.failed} fehlgeschlagen. ${c.projects[p.name]}`)
      console.log('Geräte:'); for (const [n, d] of Object.entries(c.devices)) console.log(`  ${n}, gekoppelt ${d.created}`)
      return
    }
    case 'report': {
      const f = opt('file')
      const id = addReport(c, { project: a[0], title: opt('title'), status: opt('status'), kind: opt('kind'), order: opt('order'), text: f ? readFileSync(f, 'utf8') : opt('text') })
      return console.log(`Bericht ${id} liegt bereit.`)
    }
    case 'serve': {
      const s = await serve()
      const ips = Object.values(networkInterfaces()).flat().filter(i => i.family === 'IPv4' && !i.internal && isPrivate(i.address)).map(i => i.address)
      log(`listening on ${ips.join(', ') || 'this computer only'} port ${s.address().port}`)
      return
    }
    default: console.log(HELP)
  }
}
if (process.argv[1] && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href) main(process.argv.slice(2)).catch(e => { console.error(e.message); process.exitCode = 1 })
