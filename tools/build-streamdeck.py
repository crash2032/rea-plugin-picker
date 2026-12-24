#!/usr/bin/env python3
"""Packs streamdeck/ into Extensions/PluginPicker/PluginPicker.streamDeckPlugin, with a folder layout for every Stream Deck model.

    tools/build-streamdeck.py            writes the file
    tools/build-streamdeck.py check      fails when the file is older than the sources
    tools/build-streamdeck.py <folder>   writes the unpacked plugin there (for Elgato's "streamdeck validate" and "streamdeck link")
"""
import io, json, os, sys, uuid, zipfile
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ID = 'com.abyss-prod.plugin-picker'
OUT = ROOT + '/Extensions/PluginPicker/PluginPicker.streamDeckPlugin'
# file name, device type, model as in Elgato's own default profiles, columns, rows, further controllers
MODELS = [('standard', 0, '20GAA9902', 5, 3, []), ('mini', 1, '20GAI9901', 3, 2, []), ('xl', 2, '20GAT9902', 8, 4, []), ('plus', 7, '20GBD9901', 4, 2, ['Encoder']),
          ('neo', 9, '20GBJ9901', 4, 2, ['Neo']), ('plus-xl', 13, '20GBX9901', 9, 4, ['Encoder'])]

def pack(files):                                          # not compressed and without dates: the same sources always give the same file
    b = io.BytesIO()
    with zipfile.ZipFile(b, 'w', zipfile.ZIP_STORED) as z:
        for name in sorted(files):
            i = zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0)); i.external_attr = 0o100644 << 16; i.create_system = 3
            z.writestr(i, files[name])
    return b.getvalue()

def page_dir(u):                                          # Stream Deck names page folders after the page id in base 32
    n = u.int << 2
    return ''.join('0123456789ABCDEFGHIJKLMNOPQRSTVW'[n >> 5 * (25 - i) & 31] for i in range(26)) + 'Z'

def profile(name, model, cols, rows, more):
    uid = lambda *k: uuid.uuid5(uuid.NAMESPACE_URL, '/'.join((ID, name) + k))
    page, spare, top = uid('page'), uid('default'), str(uid('profile')).upper() + '.sdProfile/'
    keys = {f'{c},{r}': {'ActionID': str(uid('key', str(c), str(r))), 'LinkedTitle': True, 'Name': 'Folder key', 'Settings': {}, 'State': 0, 'States': [{}], 'UUID': ID + '.slot'}
            for r in range(rows) for c in range(cols)}
    def body(actions): return json.dumps({'Controllers': [{'Actions': actions, 'Type': 'Keypad'}] + [{'Actions': {}, 'Type': t} for t in more], 'Icon': '', 'Name': ''})
    return pack({
        top + 'manifest.json': json.dumps({'Device': {'Model': model, 'UUID': ''}, 'Name': 'Plugin Picker', 'Pages': {'Current': str(page), 'Default': str(spare), 'Pages': [str(page)]}, 'Version': '2.0'}),
        top + f'Profiles/{page_dir(page)}/manifest.json': body(keys),
        top + f'Profiles/{page_dir(spare)}/manifest.json': body({})})

def build():
    src, files = f'{ROOT}/streamdeck/{ID}.sdPlugin', {}
    for d, _, names in os.walk(src):
        for n in names:
            if n.startswith('.'): continue
            p = os.path.join(d, n); files[os.path.relpath(p, src).replace(os.sep, '/')] = open(p, 'rb').read()
    m = json.loads(files['manifest.json'])
    m['Profiles'] = [{'Name': 'profiles/' + n, 'DeviceType': t, 'Readonly': True, 'AutoInstall': False} for n, t, *_ in MODELS]
    files['manifest.json'] = json.dumps(m, indent='\t').encode()
    for n, _, *rest in MODELS: files[f'profiles/{n}.streamDeckProfile'] = profile(n, *rest)
    return files

if __name__ == '__main__':
    files = build(); whole = pack({f'{ID}.sdPlugin/{k}': v for k, v in files.items()})
    if sys.argv[1:] == ['check']:
        if open(OUT, 'rb').read() != whole: sys.exit('PluginPicker.streamDeckPlugin is older than streamdeck/. Run python3 tools/build-streamdeck.py')
        print('Stream Deck plugin is up to date')
    elif len(sys.argv) > 1:
        for k, v in files.items():
            p = f'{sys.argv[1]}/{ID}.sdPlugin/{k}'; os.makedirs(os.path.dirname(p), exist_ok=True); open(p, 'wb').write(v)
        print(f'{sys.argv[1]}/{ID}.sdPlugin')
    else:
        open(OUT, 'wb').write(whole); print('BUILT', os.path.relpath(OUT, ROOT), len(whole), 'bytes')
