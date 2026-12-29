#!/usr/bin/env python3
"""Adds a release to index.xml, the file ReaPack reads.

    tools/index.py check v1.2.0                      the tag matches the newest entry of CHANGELOG.md
    tools/index.py mac                               the macOS file was built from the current sources
    tools/index.py add v1.2.0 <commit> <dist folder>  writes the version into index.xml

Format: https://github.com/cfillion/reapack/wiki/Index-Format
"""
import hashlib, os, re, sys, time
import xml.etree.ElementTree as ET

REPO = 'https://github.com/crash2032/rea-plugin-picker'
INDEX, CATEGORY, PACKAGE = 'Abyss Sound Studio', 'Extensions', 'PluginPicker.ext'
DESC, AUTHOR = 'Plugin Picker: browse your plugins by their looks', 'Abyss Sound Studio'
LINKS = [('website', 'https://abyss-prod.com/', 'Abyss Sound Studio'), ('website', REPO, 'Source code and help')]
BINARIES = [('darwin64', 'reaper_pluginpicker.dylib'), ('darwin-arm64', 'reaper_pluginpicker.dylib'), ('win64', 'reaper_pluginpicker-x64.dll'),
            ('linux64', 'reaper_pluginpicker-x86_64.so'), ('linux-aarch64', 'reaper_pluginpicker-aarch64.so')]
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def newest():
    s = open(ROOT + '/CHANGELOG.md', encoding='utf-8').read()
    m = re.search(r'^## (\S+)[^\n]*\n(.*?)(?=^## |\Z)', s, re.M | re.S)
    if not m: sys.exit('CHANGELOG.md has no "## version" entry')
    return m[1], m[2].strip()

def add(version, notes, commit, dist, index):
    root = ET.parse(index).getroot() if os.path.exists(index) else ET.Element('index', version='1', name=INDEX)
    root.set('name', INDEX); root.set('commit', commit)
    cat = next((c for c in root.findall('category') if c.get('name') == CATEGORY), None)
    if cat is None: cat = ET.SubElement(root, 'category', name=CATEGORY)
    pkg = next((p for p in cat.findall('reapack') if p.get('name') == PACKAGE), None)
    if pkg is None: pkg = ET.SubElement(cat, 'reapack', name=PACKAGE, type='extension')
    pkg.set('desc', DESC)
    for m in pkg.findall('metadata'): pkg.remove(m)
    meta = ET.Element('metadata'); pkg.insert(0, meta)
    for rel, href, text in LINKS: ET.SubElement(meta, 'link', rel=rel, href=href).text = text
    for v in pkg.findall('version'):
        if v.get('name') == version: pkg.remove(v)
    # No checksums: ReaPack 1.2.6 for Linux cannot calculate them with OpenSSL 3 (it asks libcrypto.so.3 for EVP_MD_size,
    # which was renamed there) and refuses every file that has one with "Checksum mismatch", "Actual:" being empty.
    for s in pkg.iter('source'): s.attrib.pop('hash', None)
    v = ET.SubElement(pkg, 'version', name=version, author=AUTHOR, time=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
    if notes: ET.SubElement(v, 'changelog').text = notes
    for platform, name in BINARIES:
        if not os.path.exists(os.path.join(dist, name)): sys.exit('missing: ' + name)
        ET.SubElement(v, 'source', platform=platform, file=name).text = f'{REPO}/releases/download/v{version}/{name}'
    d = ROOT + '/Extensions/PluginPicker'
    for name in sorted(os.listdir(d)):
        ET.SubElement(v, 'source', type='script', file='PluginPicker/' + name).text = f'{REPO}/raw/{commit}/Extensions/PluginPicker/{name}'
    d = ROOT + '/Data/toolbar_icons'                         # for a button in one of REAPER's toolbars
    for name in sorted(os.listdir(d)):
        ET.SubElement(v, 'source', type='data', file='toolbar_icons/' + name).text = f'{REPO}/raw/{commit}/Data/toolbar_icons/{name}'
    ET.indent(root)
    ET.ElementTree(root).write(index, encoding='utf-8', xml_declaration=True)

def check_mac():
    src = b''.join(open(f'{ROOT}/src/{f}', 'rb').read() for f in ('picker_view.h', 'picker_view.mm', 'reaper_pluginpicker.cpp'))
    if open(ROOT + '/prebuilt/mac/source.sha256').read().strip() != hashlib.sha256(src).hexdigest():
        sys.exit('The macOS file is older than the sources. Run tools/build-mac.sh on a Mac and commit prebuilt/mac.')
    print('macOS file is up to date')

if __name__ == '__main__':
    if sys.argv[1:] == ['mac']: check_mac(); sys.exit()
    if len(sys.argv) < 3: sys.exit(__doc__)
    version, notes = newest(); tag = sys.argv[2].removeprefix('v')
    if tag != version: sys.exit(f'Tag v{tag}, but the newest entry of CHANGELOG.md is {version}')
    if sys.argv[1] == 'add': add(version, notes, sys.argv[3], sys.argv[4], ROOT + '/index.xml'); print('index.xml:', version)
    else: print('ok', version)
