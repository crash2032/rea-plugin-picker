"""The Stream Deck plugin against a stand-in for the Stream Deck app and for REAPER. Needs Node 22 or newer. Argument: file for a picture of the keys."""
from helpers import *
import base64, hashlib, json, socket, struct, subprocess, threading, urllib.parse
ROOT=os.path.dirname(HERE); ID='com.abyss-prod.plugin-picker'; PLUG=f'{ROOT}/streamdeck/{ID}.sdPlugin/bin/plugin.mjs'
class App:
    """One websocket client, the messages it sent, and the keys as the device would show them."""
    def __init__(s,data,device):
        l=socket.create_server(('127.0.0.1',0)); s.keys={}; s.got=[]; s.settings={}
        info=json.dumps({'devices':[device]}); env=dict(os.environ,PLUGIN_PICKER_DATA=data)
        s.p=subprocess.Popen(['node',PLUG,'-port',str(l.getsockname()[1]),'-pluginUUID','P','-registerEvent','registerPlugin','-info',info],env=env); l.settimeout(20)
        s.c,_=l.accept(); h=b''
        while b'\r\n\r\n' not in h: h+=s.c.recv(4096)
        k=re.search(rb'Sec-WebSocket-Key: (\S+)',h,re.I)[1]; a=base64.b64encode(hashlib.sha1(k+b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())
        s.c.sendall(b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: '+a+b'\r\n\r\n')
        threading.Thread(target=s.read,daemon=True).start(); s.wait(lambda:s.last('registerPlugin'))
    def take(s,n):
        b=b''
        while len(b)<n:
            x=s.c.recv(n-len(b))
            if not x: raise EOFError
            b+=x
        return b
    def read(s):
        try:
            m=b''
            while True:
                a,b=s.take(2); n=b&127
                if n==126: n=struct.unpack('>H',s.take(2))[0]
                elif n==127: n=struct.unpack('>Q',s.take(8))[0]
                k=s.take(4); d=s.take(n); d=(int.from_bytes(d,'little')^int.from_bytes((k*(n//4+1))[:n],'little')).to_bytes(n,'little')
                if a&15==8: return
                m+=d
                if a&128: s.on(json.loads(m)); m=b''
        except (EOFError,OSError): pass
    def on(s,m):
        s.got.append(m); k=s.keys.get(m.get('context'))
        if m['event']=='setImage' and k: k['image']=m['payload']['image']
        if m['event']=='setTitle' and k: k['title']=m['payload']['title']
    def last(s,e): return next((m for m in reversed(s.got) if m['event']==e),None)
    def send(s,**m):
        d=json.dumps(m).encode(); n=len(d); s.c.sendall(b'\x81'+(bytes([n]) if n<126 else b'\x7e'+struct.pack('>H',n))+d)
    def wait(s,f,t=10):
        e=time.time()+t
        while not f(): assert time.time()<e,(s.p.poll(),[m['event'] for m in s.got][-8:],{k:v['title'] for k,v in s.keys.items()}); time.sleep(.01)
    def appear(s,ctx,act,col,row,settings={}):
        s.keys[ctx]={'image':None,'title':None}; s.send(event='willAppear',action=f'{ID}.{act}',context=ctx,device='D',payload={'settings':settings,'coordinates':{'column':col,'row':row}})
    def press(s,ctx,act,up=True):
        s.send(event='keyDown',action=f'{ID}.{act}',context=ctx,device='D',payload={})
        if up: s.send(event='keyUp',action=f'{ID}.{act}',context=ctx,device='D',payload={})
    def title(s,ctx): return s.keys[ctx]['title']
    def close(s): s.c.shutdown(socket.SHUT_RDWR); s.c.close(); s.p.wait(5)

install(); s=Sim(vw=1440,vh=900); wire(s); data=s.res+'/Data/PluginPicker'
names=['A Comp','B Comp','C Comp','D Comp','E Comp','F Comp','G Comp','H Comp','Very Long Equalizer Name','Synth One']
s.fx=[((('VST3i: ' if 'Synth' in n else 'VST3: ')+n+' (M)'),n.replace(' ','_')+'.vst3') for n in names]
open(s.res+'/reaper-fxtags.ini','w').write('[category]\n'+''.join(f"{n.replace(' ','_')}.vst3={'EQ' if 'Equ' in n else 'Dynamics'}\n" for n in names if 'Synth' not in n))
os.makedirs(data+'/thumbs',exist_ok=True)
for n in names[1:]: fakeimg(n,f'{data}/thumbs/{n.lower().replace(" ","_")}__m_s.png',f'{data}/thumbs/{n.lower().replace(" ","_")}__m.png')
s.ext['page']='deck'; s.run('PluginPicker_Settings.lua'); s.step(3); s.hit('Install…'); assert os.path.exists(data+'/view.tsv'); s.ext.pop('deck')      # installing the plugin leaves a list for it
def reaper(on=True):
    """What the extension does: takes the file, starts the script."""
    f=data+'/deck-command.txt'; e=time.time()+3
    while not os.path.exists(f):
        assert time.time()<e; time.sleep(.005)
    s.ext['deck_add']=open(f).read(); os.remove(f); s.log.clear(); s.run('PluginPicker_Deck.lua')

a=App(data,{'id':'D','name':'Neo','size':{'columns':4,'rows':2},'type':9})
a.appear('p','plugin',0,0,{'uid':'b_comp__m','name':'B Comp'}); a.appear('c','category',1,0,{'category':'Dynamics'}); a.appear('n','plugin',2,0)
a.wait(lambda:a.title('n')); assert a.title('p')=='B Comp' and a.title('c')=='Dynamics' and a.title('n')=='Choose\nplugin'
assert a.keys['p']['image'].startswith('data:image/png') and a.keys['c']['image'].startswith('data:image/png') and 'svg' in a.keys['n']['image']
# one plugin
a.press('p','plugin'); reaper(); assert adds(s)[0][1:3]==('VST3: B Comp (M)','Vocal'); a.wait(lambda:a.last('showOk')); assert ('show','VST3: B Comp (M)',3) in s.log
for t in s.tracks: t['sel']=False
a.press('p','plugin'); reaper(); a.wait(lambda:a.last('showAlert')); assert not adds(s); a.wait(lambda:a.title('p')=='Select\na track'); a.wait(lambda:a.title('p')=='B Comp')
s.ext['notrack']='0'; s.ext['notrackinst']='1'; n=len(s.tracks); a.press('p','plugin'); reaper(); assert len(s.tracks)==n; s.ext['notrack']='1'; a.press('p','plugin'); reaper(); assert len(s.tracks)==n+1; s.ext['notrack']='0'
# a plugin without a picture gets one, and the key shows it
a.appear('q','plugin',3,0,{'uid':'a_comp__m'}); a.wait(lambda:a.title('q')); assert 'svg' in a.keys['q']['image']
a.press('q','plugin'); reaper(); s.step(200); a.wait(lambda:a.keys['q']['image'].startswith('data:image/png'))
# REAPER is closed
a.got.clear(); a.press('p','plugin'); a.wait(lambda:a.last('showAlert')); a.wait(lambda:a.title('p')=='Open\nREAPER'); assert not os.path.exists(data+'/deck-command.txt')
# a category opens on release
a.got.clear(); a.press('c','category',up=False); time.sleep(.1); assert not a.last('switchToProfile')
a.send(event='keyUp',action=f'{ID}.category',context='c',device='D',payload={}); a.wait(lambda:a.last('switchToProfile'))
m=a.last('switchToProfile'); assert m['payload']['profile']=='profiles/neo' and m['device']=='D'
for c in 'pcnq': a.send(event='willDisappear',action='',context=c,device='D',payload={})
for i in range(8): a.appear(f's{i}','slot',i%4,i//4)
T=lambda:[a.title(f's{i}') for i in range(8)]
first=['','A Comp','B Comp','C Comp','D Comp','E Comp','F Comp','1 / 2']; a.wait(lambda:T()==first)
if len(sys.argv)>1: json.dump([[a.keys[f's{i}']['image'],a.title(f's{i}')] for i in range(8)],open(sys.argv[1],'w'))
a.press('s7','slot'); a.wait(lambda:T()==['','G Comp','H Comp','','','','','2 / 2'])
a.press('s2','slot'); reaper(); assert adds(s)[0][1]=='VST3: H Comp (M)'
a.got.clear(); a.press('s3','slot'); time.sleep(.2); assert not os.path.exists(data+'/deck-command.txt')     # an empty key
a.press('s7','slot'); a.wait(lambda:T()==first)
# a change in the picker reaches the open folder: favorites come first
s.run('PluginPicker.lua'); s.step(2); s.events.append('fav\tf_comp__m'); s.step(3); a.wait(lambda:T()==['','F Comp','A Comp','B Comp','C Comp','D Comp','E Comp','1 / 2']); s.events.append('close'); s.step(3)
a.got.clear(); a.press('s0','slot'); a.wait(lambda:a.last('switchToProfile')); assert a.last('switchToProfile')['payload']=={}
# an own list, edited from inside the open folder: order, pages, a plugin that is not installed
def edit(**k): a.send(event='sendToPlugin',action=f'{ID}.slot',context='s1',payload={'event':'folder','settings':dict({'category':'Dynamics'},**k)})
L=lambda *n:[x.lower()+'_comp__m' for x in n]
edit(show='own',list=L('H','B','A')+['gone__m','synth_one__m']); a.wait(lambda:T()==['','H Comp','B Comp','A Comp','Synth One','','',''])
edit(show='own',list=L(*'HGFEDCBA')); a.wait(lambda:T()==['','H Comp','G Comp','F Comp','E Comp','D Comp','C Comp','1 / 2'])
edit(show='fav'); a.wait(lambda:T()==['','F Comp','','','','','',''])
edit(show='own',list=L('H','B')); a.wait(lambda:T()[1:4]==['H Comp','B Comp',''])
# a key deleted from the folder in the Stream Deck app leaves no gap
a.send(event='willDisappear',action='',context='s1',device='D',payload={}); a.wait(lambda:[a.title(f's{i}') for i in (0,2,3,4)]==['','H Comp','B Comp',''])
a.appear('s1','slot',1,0); a.wait(lambda:T()[1:4]==['H Comp','B Comp',''])
# back on the first level the category key keeps what was edited
a.got.clear(); a.appear('c','category',1,0,{'category':'Dynamics'}); a.wait(lambda:a.last('setSettings')); m=a.last('setSettings'); assert m['context']=='c' and m['payload']['list']==L('H','B') and m['payload']['show']=='own'
a.got.clear(); a.appear('c2','category',2,0,{'category':'Dynamics','onlyFav':True}); a.press('c2','category'); a.wait(lambda:T()[1:3]==['F Comp','']); assert not a.last('setSettings')      # settings from 1.0
a.send(event='propertyInspectorDidAppear',action=f'{ID}.slot',context='s1',device='D'); a.wait(lambda:a.last('sendToPropertyInspector')); d=a.last('sendToPropertyInspector')['payload']; assert d['folder']['category']=='Dynamics' and d['here']=='f_comp__m' and d['room']==7
a.got.clear()
# inspector
a.send(event='sendToPlugin',action=f'{ID}.plugin',context='s1',payload={'event':'list'}); a.wait(lambda:a.last('sendToPropertyInspector'))
d=a.last('sendToPropertyInspector')['payload']; assert d['categories']==['All','Instruments','Dynamics','EQ','Favorites','Recent'] and len(d['plugins'])==10
a.wait(lambda:os.path.exists(data+'/deck-version.txt')); a.close()
# every layout has a folder key in every place
import zipfile, io
sys.path.insert(0,ROOT+'/tools'); B=__import__('build-streamdeck'); f=B.build()
for n,_,_,c,r,_ in B.MODELS:
    z=zipfile.ZipFile(io.BytesIO(f[f'profiles/{n}.streamDeckProfile'])); k=[json.loads(z.read(x)) for x in z.namelist() if '/Profiles/' in x]
    assert sorted(len(q['Controllers'][0]['Actions']) for q in k)==[0,c*r]
# settings: the button knows what is installed
s.run('PluginPicker_Settings.lua'); s.step(3); s.shot('/tmp/settings.png')
print('ALL OK')
