"""Prints the reason and the crashed thread of every .ips crash report in a folder."""
import glob
import json
import sys

for f in glob.glob(sys.argv[1] + '/*.ips'):
    head, body = open(f, encoding='utf-8').read().split('\n', 1)
    r = json.loads(body)
    print(f, r.get('exception'), r.get('termination'), r.get('asi'))
    images = r['usedImages']
    for key in ('lastExceptionBacktrace',):
        for x in r.get(key, [])[:25]:
            print('  exc', images[x['imageIndex']].get('name'), x.get('symbol'), x.get('sourceFile'), x.get('sourceLine'))
    for t in r['threads']:
        if t.get('triggered'):
            for x in t['frames'][:30]:
                print('  ', images[x['imageIndex']].get('name'), x.get('symbol'), x.get('sourceFile'), x.get('sourceLine'))
