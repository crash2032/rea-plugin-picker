"""The controller script against a stand-in for REAPER and for the overlay (the overlay itself is tested in REAPER)."""
from helpers import *
install(); s=Sim(vw=1440,vh=900); wire(s); P='PluginPicker.lua'
def go(): s.log.clear(); s.events=[]; s.said=s.box=None; s.run(P); s.step(16); assert s.open
def send(ev,name=None,*a,n=12): s.events.append('\t'.join([ev]+([s.view['fx'][name]['uid']] if name else [])+[str(x) for x in a])); s.step(n)
def over(): s.step(3); assert s.dead and not s.open
def cats(n='HardStop'): return s.view['fx'][n]['cats']
# the very first opening: the overlay is there before REAPER's plugin list is asked for, which can take long
real=s.r_EnumInstalledFX; asked=[]; s.r_EnumInstalledFX=lambda i: (asked.append(i),real(i))[1]
s.run(P); assert s.open and not asked and not s.view['fx'] and 'first time' in s.said; s.events.append('close'); s.step(3); assert not asked; s.step(16); assert asked and not s.open and s.dead and s.asked>50
s.ext.clear(); asked.clear(); go(); assert asked; del s.r_EnumInstalledFX
# the next start of REAPER: last session's list at once, with today's settings
s.events.append('close'); s.step(3); n=len(s.view['fx']); s.ext.clear(); s.ext['view']='Clipper\n30\nab'; s.ext['thumb']='99'; s.said=None; s.run(P); assert s.open and len(s.view['fx'])==n and s.view['opt']['filter']=='Clipper' and s.view['opt']['thumb']=='99' and s.view['cats']['fx']==['Clipper','Other'] and s.said
s.events.append('close'); s.step(20); s.ext.clear()
go(); v=s.view
assert len(v['fx'])>50 and s.target=='Add to: 1 · Vocal' and v['cats']['fx']==['Clipper','Other'] and v['cats']['inst']==['Instruments'] and {f['cats'] for f in v['fx'].values() if f['inst']=='1'}=={'Instruments'} and v['opt']['thumb']=='120'
assert not any(n.startswith('ReaComp') or n.startswith('AUDelay') for n in v['fx'])
auto=cats()
# click: the overlay closes first, then the plugin is added, opened and photographed
assert v['fx']['HardStop']['has']=='0'
send('add','HardStop',0,n=1); assert not s.open and not adds(s); s.step(12); assert adds(s)[0][1:3]==('VST3: HardStop (Raytown Productions)','Vocal'); s.step(200); over()
assert len(os.listdir(D+'thumbs'))==2; go(); assert s.view['fx']['HardStop']['has']=='1' and s.view['fx']['HardStop']['uses']=='1'
# Shift+click keeps it open
send('add','HardStop',1); assert s.open and len(adds(s))==1 and 'HardStop' in s.said
# menu
send('fav','HardStop'); assert s.view['fx']['HardStop']['fav']=='1'
send('cat','HardStop','Tape'); assert cats()=='Clipper|Tape' and s.said=='HardStop: Clipper, Tape'; send('cat','HardStop','Clipper'); assert cats()=='Tape'      # several at once: a click puts it in or takes it out
send('cat','HardStop','Tape'); assert cats()=='Other'; send('cat','HardStop','Mine'); assert cats()=='Mine'; send('cat','HardStop','Tape'); send('cat','HardStop','Other'); assert cats()=='Other'; send('cat','HardStop','Tape'); assert cats()=='Tape'
s.inp='Mine; EQ'; send('custom','HardStop','Tape',40,'hard'); assert cats()=='Mine|EQ' and s.open and s.view['opt']['offset']=='40' and s.view['opt']['query']=='hard'
send('auto','HardStop'); assert cats()==auto,cats()
send('hide','HardStop'); assert s.view['fx']['HardStop']['hidden']=='1'; send('hide','HardStop')
send('delprev','HardStop'); assert s.view['fx']['HardStop']['has']=='0' and not os.listdir(D+'thumbs')
s.events.append('thumb\t150'); s.step(); assert s.ext['thumb']=='150'
s.events.append('add\tgone\t0'); s.step(2); assert s.open
s.events.append('close'); over()
# new track
n=len(s.tracks); go(); assert s.view['opt']['thumb']=='150'; send('addnew','HardStop'); s.step(200); assert len(s.tracks)==n+1; over()
# nothing selected: a click does nothing and says nothing, or adds a track, as set
for t in s.tracks: t['sel']=False
go(); n=len(s.tracks); assert s.target=='',s.target
for f in ('TDR Nova','Kontakt 8'): send('add',f,0); assert s.open and not adds(s) and len(s.tracks)==n and s.said is None and s.box is None
send('add','TDR Nova',1); assert s.open and not adds(s); s.events.append('close'); over()
s.ext['notrack']='1'; go(); assert s.target=='Add to: new track'
send('add','TDR Nova',0); assert adds(s)[0][2]=='TDR Nova' and len(s.tracks)==n+1 and [t for t in s.tracks if t['sel']]==[s.tracks[-1]]; s.step(200); over()
for t in s.tracks: t['sel']=False
go(); send('add','TDR Nova',1); send('add','HardStop',1); assert s.open and len(s.tracks)==n+2 and len(s.tracks[-1]['fx'])==2 and s.target.endswith('TDR Nova'); s.events.append('close'); over(); del s.ext['notrack']
# drag onto a track, and onto nothing
go(); send('drag','HardStop'); assert s.label=='HardStop'; s.trackat=s.tracks[1]; s.step(); assert s.label.startswith('→'); send('drop','HardStop',5,5); assert len(adds(s))==1; s.step(200); over()
s.trackat=None; go(); send('drag','HardStop'); send('drop','HardStop',5,5); assert not adds(s); over()
# called from an FX window: the plugin goes into that chain, whatever is selected
s.tracks[0]['name']='Track 9 (input FX chain)'
for title,name,rec,label in (('FX: Track 1 "Track 9 (input FX chain)"','Track 9 (input FX chain)',False,'1 · Track 9 (input FX chain)'),('FX: Track 2 (input FX chain)',s.tracks[1]['name'],True,None),('FX: Master Track','MASTER',False,'Master'),('FX: Monitoring','MASTER',True,'Monitoring FX')):
    s.ext['chain']=title; go(); assert 'chain' not in s.ext and (not label or s.target=='Add to: '+label),s.target
    send('add','TDR Nova',0); a=adds(s); assert len(a)==1 and a[0][2]==name and a[0][4]==rec,(title,a); s.step(200); over(); assert [l for l in s.log if l[0]=='show'][-1][2]==1
s.ext['chain']='FX: Item "x"'; go(); send('add','TDR Nova',0); assert any(l[0]=='takeadd' for l in s.log) and ('takeshow',0,1) in s.log; over()
s.ext['chain']='spot:2:0:-1'; go(); assert s.target=='Add to: Track 2' or s.target.startswith('Add to: 2 '),s.target; assert 'input' not in s.target; send('add','TDR Nova',0); s.step(200); assert adds(s)[-1][2]==s.tracks[1]['name'] and ('show',s.tracks[1]['fx'][-1],3) in s.log; over()      # a click on an FX button: the plugin in a window of its own
s.ext['chain']='spot:-1:0:3'; go(); assert s.target=='Add to: Master'; s.events.append('close'); over(); s.ext['chain']='spot:1:1:-1'; go(); assert s.target.endswith('(input FX)'); s.events.append('close'); over()
s.ext['chain']='FX: Track 77'; go(); assert '77' not in s.target; s.events.append('close'); over(); s.tracks[0]['name']='Vocal'
# a plugin that does not load
s.tracks[0]['sel']=True; s.fails={f[0] for f in s.fx}; go(); send('add','TDR Nova',0); assert s.box and not s.open; over(); s.fails=set()
# removed from disk: gone from the list
p=next(i for f,i in s.fx if 'HardStop' in f); shutil.rmtree(p); go(); assert 'HardStop' not in s.view['fx']; os.makedirs(p); s.events.append('close'); over()
# other windows
for ev,f in (('settings','Settings'),('scan','Scan')): go(); s.events.append(ev); over(); assert s.cmds[-1].endswith(f+'.lua')
go(); send('retake','HardStop','Clipper',60,'x'); over(); assert s.ext['retake'] and s.ext['view']=='Clipper\n60\nx'; del s.ext['retake']
go(); assert s.view['opt']['filter']=='Clipper' and s.view['opt']['offset']=='60' and 'view' not in s.ext; s.events.append('close'); over()
# settings: found by their names in the window
def tip(q,l): x,y=q.at(l); q.move(x,y); q.step(40); return getattr(q,'tooltip','')      # what shows when the mouse rests there
def settings(page='plugins'): s.ext['page']=page; s.run('PluginPicker_Settings.lua'); s.step(3); assert 'page' not in s.ext
settings(); s.hit('CLAP'); assert s.ext['clap']=='1'; s.hit('CLAP'); assert s.ext['clap']=='0'; n=len(s.exec); s.hit('abyss-prod.com'); assert s.exec[n:]==['/usr/bin/open https://abyss-prod.com/'] and s.cursor==32649
s.hit('Picker'); s.pick('Add a new track'); s.hit('Do nothing',1); assert s.ext['notrackinst']=='1' and 'notrack' not in s.ext,s.ext; s.hit('Do nothing'); assert s.ext['notrack']=='1'; s.ext.pop('notrackinst'); s.ext['notrack']='0'; s.keys=[27]; s.step(2); settings('picker'); s.pick('Add a new track'); s.hit('Do nothing'); assert (s.ext['notrack'],s.ext['notrackinst'])==('1','0'); s.hit('Do nothing'); assert s.ext['notrackinst']=='1'; s.pick('Do nothing'); s.hit('Add a new track',1); s.hit('Add a new track'); assert (s.ext.pop('notrack'),s.ext.pop('notrackinst'))==('0','0'); s.shot('/tmp/notrack.png')
s.pick('Replace Add'); s.hit('Add Picker Button'); assert s.ext['fxbutton']=='2'; s.step(2); assert 'Option+click Add' in tip(s,'Picker in FX windows') and tip(s,'Adding a plugin')==''; s.pick('Off'); s.hit('Replace Add'); assert s.ext['fxbutton']=='0'; s.pick('Add Picker Button'); s.hit('Off'); assert s.ext['fxbutton']=='1'
x,y=s.at('72%'); s.move(x+30,y); s.step(); s.G.mouse_cap=1; s.step(2); assert 'dim' not in s.ext; s.move(x-60,y); s.step(2); s.G.mouse_cap=0; s.step(2); assert s.ext['dim']=='30',s.ext.get('dim'); s.ext['dim']='72'
# only selected categories: All keeps every plugin, the file for the overlay and for Stream Deck loses the category
settings('categories'); s.pick('Only selected'); s.hit('All categories'); assert s.ext['catmode']=='1'; s.step(2); s.hit('Clipper'); assert s.ext['cathide']=='Clipper',s.ext; s.keys=[27]; s.step(2)
v=read_view(D+'view.tsv'); assert v['cats']['fx']==['Other'] and v['fx']['HardStop']['cats']=='Clipper' and 'Clipper' in v['cats']['allfx']
go(); assert s.view['cats']['fx']==['Other'] and 'HardStop' in s.view['fx']; s.events.append('close'); over()
settings('categories'); s.hit('Select none'); assert s.ext['cathide']=='Clipper|Other'; s.hit('Select all'); assert s.ext['cathide']==''; s.ext['cathide']='Clipper'; s.pick('All categories'); s.hit('Only selected'); s.keys=[27]; s.step(2); assert read_view(D+'view.tsv')['cats']['fx']==['Clipper','Other']
s.ext.pop('catmode'); s.ext.pop('cathide')
s.run('PluginPicker_Scan.lua'); s.step(9)
# REAPER goes down while a plugin loads: that plugin is left out, the recapture goes on with the rest
s.ext['scan_all']='1'; s.run('PluginPicker_Scan.lua'); s.step(3); s.hit('Start'); s.step(400)
j=open(D+'scan-now.txt').read(); rest=open(D+'scan-rest.txt').read().split(); assert j and rest and j not in rest
had=[l[1] for l in s.log if l[0]=='add']; s.new(); s.projects=['P0']; s.cur=0; s.tracks=s.ptracks['P0']; s.log.clear()
s.run('PluginPicker_Scan.lua'); s.step(3); assert not os.path.exists(D+'scan-rest.txt') and [l for l in open(D+'plugins.tsv') if l.startswith(j+'\t')][0].split('\t')[7].strip()=='crashed'; s.shot('/tmp/scan.png')
s.hit('Start'); s.step(12); assert open(D+'scan-now.txt').read()==rest[0],(open(D+'scan-now.txt').read(),rest[:2])
s.ext.pop('scan_all',None); s.hit('Stop'); s.step(3); assert not os.path.exists(D+'scan-now.txt') and not os.path.exists(D+'scan-rest.txt')
s.ext['scan_all']='1'; s.run('PluginPicker_Scan.lua'); s.step(3); s.hit('Start'); s.step(12); assert open(D+'scan-now.txt').read()!=j and j not in open(D+'scan-rest.txt').read().split(); s.hit('Stop'); s.step(3)
# REAPER start: pictures only
s.open=False; s.ext['preload']='1'; s.r_EnumInstalledFX=lambda i: 1/0; s.run(P); assert s.preloaded and not s.open and 'preload' not in s.ext; s.preloaded=None; s.ext['preload']='2'; s.run(P); assert not s.preloaded; del s.r_EnumInstalledFX
# Windows and Linux: the extension takes the picture, folders cannot be opened as files, sites open differently
for system,cut,opens in (('Win64','27','cmd.exe'),('Other','27','xdg-open')):
    install(); s=Sim(vw=2880,vh=1800); wire(s); s.system=system; s.ext.pop('crop',None); go(); assert s.view['opt']['crop']==cut and len(s.view['fx'])>50
    send('add','HardStop',0); s.step(200); over(); assert s.captured=='hwnd' and not any('capture.sh' in c for c in s.exec) and len(os.listdir(D+'thumbs'))==2
    s.run('PluginPicker_Settings.lua'); s.step(3); s.hit('abyss-prod.com'); assert opens in s.exec[-1]; assert (s.G.w,s.G.h)==(1520,1280),(s.G.w,s.G.h); s.shot('/tmp/settings_win.png')
    # an error in the script while scanning: everything is put away, the plugin is not called crashed
    s.r_PluginPicker_Capture=lambda *a: 1/0; s.projects=['P0']; s.cur=0; s.ext['scan_all']='1'; n=len(s.projects)
    s.run('PluginPicker_Scan.lua'); s.step(3); assert (s.G.w,s.G.h)==(1040,840); s.hit('Start'); s.step(400)
    assert [l for l in s.log if l[0]=='console'] and not os.path.exists(D+'scan-now.txt') and not os.path.exists(D+'scan-rest.txt') and s.cur==0
    s.run('PluginPicker_Scan.lua'); s.step(3); assert 'crashed' not in open(D+'plugins.tsv').read()
# "Retry skipped" takes both kinds
s.G.x=0; f=open(D+'plugins.tsv','a'); f.write('hardstop__raytown_productions\t\t\t\t\t\t\tcrashed\n'); f.close()
settings('previews'); s.G.mouse_x=1000; s.G.mouse_wheel=-9000; s.hit('Retry…'); assert 'crashed' not in open(D+'plugins.tsv').read()
# "Clear previews": the pictures go, everything else stays
T=D+'thumbs/'; os.makedirs(T,exist_ok=True); open(T+'notes.txt','w').write('x')
for n in ('hardstop__raytown_productions','gone__x'): fakeimg(n,T+n+'_s.png',T+n+'.png')
rows=[l.split('\t') for l in open(D+'plugins.tsv').read().split('\n') if l and not l.startswith('hardstop__')]; rows.append(['hardstop__raytown_productions','Clipper','','1','','7','99','failed','500','300','3']); rows.append(['bad__x','','','','','','','crashed','','',''])
open(D+'plugins.tsv','w').write('\n'.join('\t'.join(l) for l in rows)+'\n')
s=Sim(vw=2880,vh=1800); s.system='Other'; s.box=''; wire(s); settings('previews'); s.G.mouse_x=1000; s.G.mouse_wheel=-9000; s.answer=7; s.hit('Delete…'); assert 'Delete all previews? 4' in s.box or '%d files'%len([f for f in os.listdir(T) if f.endswith('.png')]) in s.box,s.box
assert os.path.exists(T+'hardstop__raytown_productions.png'); s.answer=6; s.hit('Delete…'); assert os.listdir(T)==['notes.txt'],os.listdir(T)
db={l.split('\t')[0]:l.split('\t') for l in open(D+'plugins.tsv').read().split('\n')}; assert db['hardstop__raytown_productions'][1:]==['Clipper','','1','','7','99','','','','4','',''],db['hardstop__raytown_productions']; assert db['bad__x'][7]=='crashed'
v=[l.split('\t') for l in open(D+'view.tsv') if l.startswith('P\thardstop__')][0]; assert v[6]=='0' and v[10]=='1'; s.step(2); assert not s.sees('Delete…') and not s.sees('Recapture…')
# a plugin that is slow to draw is looked at again, a window that stays empty is not kept as a picture
for blank,want in ((3,'ok'),(10**6,'failed')):
    s=Sim(vw=2880,vh=1800); s.system='Win64'; wire(s); s.fx=s.fx[:0]+[('VST3: Slow (M)','slow.vst3')]; left=[blank]; real=s.r_PluginPicker_Capture
    def cap(*a,left=left,real=real): left[0]-=1; return 'blank' if left[0]>=0 else real(*a)
    s.r_PluginPicker_Capture=cap; s.projects=['P0']; s.cur=0; s.run('PluginPicker_Scan.lua'); s.step(3); s.hit('Start'); s.step(900)
    m=[l.split('\t') for l in open(D+'plugins.tsv') if l.startswith('slow__m')]; assert m and (m[0][7]=='failed')==(want=='failed') and os.path.exists(T+'slow__m.png')==(want=='ok'),(want,m,left)
    for f in os.listdir(T): os.remove(T+f) if f.startswith('slow') else None
    open(D+'plugins.tsv','w').write('')
# a small screen: the window stays inside it
s=Sim(vw=1366,vh=768); s.system='Win64'; wire(s); s.run('PluginPicker_Settings.lua'); s.step(3); assert s.G.w<=1346 and s.G.h<=708
# REAPER refuses other types when a script calls a function of an extension
src=open(os.path.dirname(HERE)+'/src/reaper_pluginpicker.cpp').read(); api=re.findall(r'API\("\w+",[^"]+"([^"]+)"\)',src); assert len(api)==15
for d in api:
    ret,types=d.split('\\0')[:2]; assert {ret,*types.split(',')}<={'','void','bool','int','double','const char*','void*'},d

# categories are REAPER's own; one plugin list, tags by file name
def lst(fx,tags,**ext):
    install(); open('/tmp/rp/reaper-fxtags.ini','w').write('[category]\n'+''.join('%s=%s\n'%t for t in tags.items()))
    q=Sim(vw=1440,vh=900); q.fx=fx; q.ext.update(ext); wire(q); q.run(P); q.step(16); return q.view
v=lst([('VST3: B (M)','b.vst3'),('VST3: A Limiter (M)','a.vst3'),('VST3: C (M)','c.vst3'),('VST3i: S (M)','s.vst3'),('VST3i: T (M)','t.vst3')],{'b.vst3':'Zed|My things','a.vst3':'dynamics','s.vst3':'Synth'})
assert v['cats']=={'inst':['Instruments'],'fx':['dynamics','My things','Zed','Other'],'allinst':['Instruments'],'allfx':['dynamics','My things','Zed','Other']},v['cats']
assert {n:f['cats'] for n,f in v['fx'].items()}=={'A Limiter':'dynamics','B':'Zed|My things','C':'Other','S':'Instruments','T':'Instruments'} and v['fx']['S']['kind']=='Synth'
# mono versions, any maker
fx=[('VST3: '+n+' (M)','%d.vst3'%i) for i,n in enumerate(['EQ Mono','EQ Stereo','Comp','Comp Mono','Comp Stereo','Tool (Mono)','Tool (stereo)','Solo Mono','Monolith','Demono'])]
assert set(lst(fx,{'0.vst3':'Kept'})['fx'])=={'EQ','Comp','Comp Stereo','Tool','Solo','Monolith','Demono'} and len(lst(fx,{},mono='0')['fx'])==10
v=lst(fx,{'0.vst3':'Kept'}); assert v['fx']['EQ']['cats']=='Kept'
# Manage categories: REAPER's file is changed where it has to be and nowhere else
TAGS='/tmp/rp/reaper-fxtags.ini'
FX=[('VST3: Alpha (M)','/tmp/vst3/Al pha-1.vst3'),('VST: Alpha (M)','/tmp/vst3/alpha.dll'),('AU: Alpha (M)','M: Alpha'),('VST3: Alpha Mono (M)','/tmp/vst3/Alpha Mono.vst3'),('VST3: Beta (M)','/tmp/vst3/Shell.vst3<12'),('VST3: Gamma (M)','/tmp/vst3/G+a&b.vst3{ABC'),('VST3i: Delta (M)','/tmp/vst3/Delta.vst3'),('JS: Echo','misc/echo_one'),('VST3: Gone (M)','/tmp/vst3/Gone.vst3')]
START='[category]\r\nAl_pha_1.vst3=EQ\r\nM: Alpha=EQ\r\nShell.vst3<12=EQ|Dynamics\r\nGone.vst3=EQ|Old\r\nDelta.vst3=Synth\r\nuninstalled.vst3=Dynamics|EQ\r\n\r\n[developer]\r\nAl_pha_1.vst3=EQ=Maker\r\n[other]\r\nEQ=EQ\r\n'
def manage(system='macOS-arm64',**ext):
    install(); open(TAGS,'w',newline='').write(START); open('/tmp/rp/reaper-vstplugins64.ini','w').write('[vstcache]\nG_a_b.vst3=0,1,Gamma\n')
    q=Sim(vw=2880,vh=1800); q.system=system; q.fx=FX; shutil.rmtree('/tmp/vst3/Gone.vst3',ignore_errors=True)
    for n,i in FX[:-1]:
        if i[0]=='/': os.makedirs(re.sub('[<{].*','',i),exist_ok=True)
    q.ext.update(ext); wire(q); os.makedirs(D,exist_ok=True); open(D+'plugins.tsv','w').write('alpha__m\tMine\t\t1\nbeta__m\tMine\n'); q.run('PluginPicker_Categories.lua'); q.step(4); return q
def tags(): return open(TAGS,newline='').read()
for system in ('macOS-arm64','Win64','Other'):
    q=manage(system); assert q.at('Dynamics',cat=True) and q.at('Beta')[0]<600 and not q.sees('Gone') and [w[0] for w in q.words[-1]].count('Alpha')==1,q.words[-1]
    # from the right column into the middle one, two at a time
    q.hit('Alpha'); q.step(20); q.hit('Gamma',mod=4); q.drag('Gamma',(400,400),shot='/tmp/manage_%s.png'%system[:3]); assert q.sees('Added to Dynamics: 2 plugins'),q.words[-1]
    assert tags()==START
    # Cancel asks, Save writes
    q.answer=7; q.hit('Cancel'); assert 'Discard' in q.box and q.win; q.hit('Save'); assert not q.win and q.reloads==1 and not q.cmds
    t=tags(); assert t==START.replace('Al_pha_1.vst3=EQ\r','Al_pha_1.vst3=EQ|Dynamics\r').replace('M: Alpha=EQ\r','M: Alpha=EQ|Dynamics\r').replace('|EQ\r\n\r\n','|EQ\r\nalpha.dll=EQ|Dynamics\r\nAlpha_Mono.vst3=EQ|Dynamics\r\nG_a_b.vst3=Dynamics\r\n\r\n'),t
    assert open(D+'reaper-fxtags-first.ini',newline='').read()==START and open(D+'reaper-fxtags-backup.ini',newline='').read()==START
    db=open(D+'plugins.tsv').read(); assert 'alpha__m\t\t\t1' in db and 'beta__m\tMine' in db; assert read_view(D+'view.tsv')['fx']['Alpha']['cats']=='EQ|Dynamics'
# rename, also into one that exists, and delete: plugins that are not installed follow
q=manage(page='categories'); q.inp='Equal | izer'; q.pick('Rename…'); q.hit('EQ',cat=True,btn=2); assert q.sees('Equal izer') and not q.sees('EQ'); q.answer=6; q.inp='dynamics'; q.hit('Equal izer',cat=True,btn=2); assert 'already' in q.box and not q.sees('Equal izer')
q.pick('Delete'); q.hit('Synth',cat=True,btn=2); assert not q.sees('Synth'); q.hit('Save'); t=tags(); assert 'Al_pha_1.vst3=Dynamics\r' in t and 'Shell.vst3<12=Dynamics\r' in t and 'Gone.vst3=Dynamics|Old\r' in t and 'uninstalled.vst3=Dynamics\r' in t and 'Delta.vst3=\r' in t and t.endswith('[other]\r\nEQ=EQ\r\n'),t
assert q.cmds[-1].endswith('Settings.lua') and q.ext['page']=='categories'
# from the middle: move to another category, out of it, menu and key; the category stays until it is saved
q=manage(); q.hit('EQ',cat=True); q.drag('Beta','Synth'); q.hit('Synth',cat=True); assert q.sees('Moved to Synth: 1 plugin') and q.at('Beta')[0]<600; q.drag('Beta',(800,300)); assert q.sees('Removed from Synth: 1 plugin')
q.hit('Delta'); q.keys=[8]; q.step(2); assert q.sees('Synth') and q.sees('Drag plugins here from the right column.'); q.keys=[ord('g')]; q.step(3); assert q.sees('Gamma') and not q.sees('Echo'); q.pick('Add to Synth'); q.hit('Gamma',btn=2); q.keys=[27]; q.step(3); assert q.sees('Echo')
q.inp='Noise'; q.pick('New category with this plugin…'); q.hit('Echo',btn=2); assert q.sees('Noise'); q.inp='Empty'; q.hit('+'); q.answer=6; q.canreload=False; q.keys=[19]; q.step(2); assert 'F5' in q.box
t=tags(); assert 'echo_one=Noise\r' in t and 'G_a_b.vst3=Synth\r' in t and 'Delta.vst3=\r' in t and 'Shell.vst3<12=Dynamics\r' in t and 'Empty' not in t,t
# double click, Cmd+A, closing the window with unsaved changes, a file that is not there yet
q=manage(); q.hit('Synth',cat=True); q.step(20); p=q.at('Gamma'); q.click(*p); q.click(*p); assert q.sees('Added to Synth: 1 plugin'); q.r_ShowMessageBox=None
q=manage(); q.hit('Synth',cat=True); q.hit('Echo'); q.keys=[1]; q.step(2); q.keys=[13]; q.step(2); assert q.sees('Added to Synth: 4 plugins'),q.words[-1]; q.answer=6; q.win=None; q.step(2); assert 'Save the changes' in q.box and 'echo_one=Synth' in tags() and q.dead
q=manage(); os.remove(TAGS); q.run('PluginPicker_Categories.lua'); q.step(4); q.inp='New'; q.pick('New category with this plugin…'); q.hit('Beta',btn=2); q.hit('Save'); assert tags()=='[category]\nShell.vst3<12=New\n',tags()
# "Show in Picker": only after Save, REAPER's file stays as it is, All and Instruments are always there
q=manage(); q.hit('EQ',cat=True); q.hit('Show in Picker'); assert any('hidden' in w[0] for w in q.words[-1]) and 'cathide' not in q.ext; q.answer=6; q.hit('Cancel'); assert 'Discard' in q.box and 'cathide' not in q.ext and not q.win
q=manage(); q.hit('EQ',cat=True); q.hit('Show in Picker'); q.shot('/tmp/show.png'); q.hit('No category',cat=True); q.hit('Show in Picker'); q.hit('Synth',cat=True); q.hit('Show in Picker'); assert any('Only instruments' in w[0] for w in q.words[-1]); q.hit('Save')
v=read_view(D+'view.tsv'); assert q.ext['cathide']=='EQ|Other' and q.ext['catmode']=='1' and tags()==START and not getattr(q,'reloads',0) and v['cats']['fx']==['Mine'] and v['cats']['inst']==['Instruments'] and 'Alpha' in v['fx'],(q.ext,v['cats'])
q=manage(catmode='1',cathide='EQ|Other'); q.inp='Tone'; q.pick('Rename…'); q.hit('EQ',cat=True,btn=2); q.hit('No category',cat=True); q.hit('Show in Picker'); q.hit('Save'); assert q.ext['cathide']=='Tone' and 'Al_pha_1.vst3=Tone' in tags()
q=manage(catmode='1',cathide='EQ'); q.pick('Delete'); q.hit('EQ',cat=True,btn=2); q.hit('Save'); assert q.ext['cathide']=='' and q.ext['catmode']=='1'
q=manage(catmode='0',cathide='EQ|Dynamics'); q.hit('EQ',cat=True); q.hit('Show in Picker'); q.hit('Save'); assert q.ext['cathide']=='EQ'      # all were shown: only this one goes
# User folders. The rules of smart folders are those of WDL/has_strings.h, the numbers in the comments were seen in REAPER
def write_folders(f):
    o=''.join(f'[Folder{k+3}]\n'+''.join(f'Item{j}={a}\nType{j}={b}\n' for j,(a,b) in enumerate(l))+f'Nb={len(l)}\n\n' for k,(n,l) in enumerate(f))
    open('/tmp/rp/reaper-fxfolders.ini','w').write(o+'[Folders]\n'+''.join(f'Id{k}={k+3}\nName{k}={n}\n' for k,(n,_) in enumerate(f))+f'NbFolders={len(f)}\n')
q=manage(); lua=q.L.eval("function(d) return dofile(d..'core.lua').smart end")(os.path.dirname(HERE)+'/Extensions/PluginPicker/')
for flt,name,want in (('EQ','VST3: Pro-Q EQ (Fab)',1),('eq fab','VST3: Pro-Q EQ (Fab)',1),('eq xyz','VST3: Pro-Q EQ (Fab)',0),('comp OR eq','VST: ReaEQ (Cockos)',1),('comp or eq','VST: ReaEQ (Cockos)',0),('eq NOT waves','VST3: Q EQ (Waves)',0),('eq NOT waves','VST: ReaEQ (Cockos)',1),
    ('(comp OR eq) NOT waves','VST: ReaEQ (Cockos)',0),('( comp OR eq ) AND NOT waves','VST: ReaEQ (Cockos)',1),('( comp OR eq ) AND NOT waves','VST3: Q EQ (Waves)',0),('NOT ( comp OR eq )','VST3: Q EQ (Waves)',0),('NOT ( comp OR eq )','VST3: Delay (Waves)',1),('(waves)','VST3: Q (Waves)',1),('"eq"','VST: ReaEQ (Cockos)',0),('"eq"','VST3: Q EQ (Waves)',1),
    ('"ssl e"','VST3: SSL E Strip (U)',1),('"q eq"','VST3: Q  EQ',0),('^vst3: comp','VST3: Bus Comp (I)',1),('^eq','VST3: EQ',0),('eq$','VST3: Q EQ',1),('eq$','VST3: EQ x',0),('" eq"','VST3: EQual',1),('" eq"','VST: ReaEQ',0),('a OR b c','x b',0),('a b OR c','x c',1),("'(Cockos)' OR '^JS: x$'",'VST: ReaEQ (Cockos)',1),('[x-y] 100%','JS: [X-Y] 100% wet',1)):
    assert bool(lua(flt,name))==bool(want),(flt,name)
write_folders([('My EQs',[('/tmp/vst3/Al pha-1.vst3',3),('misc/echo_one',2)]),('dynamics',[('M: Alpha',5)]),('Moved | here',[('C:\\Old\\Delta.vst3',3),('chain.RfxChain',1000)]),('Smart',[('NOT ( alpha OR echo ) ^vst',1048576)]),('Empty',[]),('Two',[('beta',1048576),('/tmp/vst3/Gone.vst3',3)]),('2nd',[('/tmp/vst3/alpha.dll',3)])])
def cats(**k):
    for a,b in k.items(): q.ext[a]=b
    q.ext['page']='categories'; q.run('PluginPicker_Settings.lua'); q.step(3); q.keys=[27]; q.step(2); q.ext.pop('page',None); q.run(P); q.step(16); v=q.view; q.events.append('close'); q.step(20); return v
base=cats(folders='0',js='1'); os.remove(D+'plugins.tsv'); base=cats(); assert base['cats']['fx']==['Dynamics','EQ','Other'] and base['cats']['inst']==['Instruments']
v=cats(folders='1'); f=v['fx']; assert f['Alpha']['cats']=='EQ|My EQs|Dynamics|2nd' and f['Echo']['cats']=='My EQs' and f['Delta']['cats']=='Instruments|Moved / here|Smart' and f['Beta']['cats']=='EQ|Dynamics|Smart' and f['Gamma']['cats']=='Smart',{k:x['cats'] for k,x in f.items()}
assert v['cats']['fx']==['My EQs','Dynamics','Moved / here','Smart','2nd','EQ']      # folders first, as REAPER has them
assert True and v['cats']['inst']==['Instruments'] and v['cats']['allfx']==['Dynamics','EQ','Other'],v['cats']
v=cats(native='0'); f=v['fx']; assert f['Alpha']['cats']=='My EQs|dynamics|2nd' and f['Beta']['cats']=='Smart' and f['Delta']['cats']=='Instruments|Moved / here|Smart' and v['cats']['fx']==['My EQs','dynamics','Moved / here','Smart','2nd'],v['cats']
# settings: the second switch is there only with folders, a folder can be switched off, a category set in the picker stays
q.ext.update(folders='0',native='1'); q.ext['page']='categories'; q.run('PluginPicker_Settings.lua'); q.step(3); assert not q.sees('Include REAPER Categories'); q.hit('Include User Folders'); q.step(2); assert q.ext['folders']=='1'; q.hit('Include REAPER Categories'); assert q.ext['native']=='0'; q.shot('/tmp/folders.png')
q.pick('Only selected'); q.hit('All categories'); q.step(2); q.hit('My EQs'); q.keys=[27]; q.step(2); v=read_view(D+'view.tsv'); assert 'My EQs' not in v['cats']['fx'] and 'Smart' in v['cats']['fx'] and v['fx']['Echo']['cats']=='My EQs'
q.run(P); q.step(16); q.events.append('cat\t'+q.view['fx']['Echo']['uid']+'\tMine'); q.step(3); assert q.view['fx']['Echo']['cats']=='Mine|My EQs' and 'Mine' in q.view['cats']['allfx']
# the button in the corner of the picker: folders, categories, and off
q.ext.update(folders='0',native='1',catmode='0'); q.events.append('close'); q.step(3); q.run(P); q.step(16); assert q.view['opt']['switch']=='Show Folders' and 'EQ' in q.view['cats']['fx']
q.events.append('switch'); q.step(3); assert q.open and (q.ext['folders'],q.ext['native'])==('1','0') and q.view['opt']['switch']=='Show Categories' and q.view['cats']['fx']==['My EQs','dynamics','Moved / here','Smart','2nd','Mine'],q.view['cats']
q.events.append('switch'); q.step(3); assert (q.ext['folders'],q.ext['native'])==('0','1') and 'My EQs' not in q.view['cats']['fx']; q.ext['folders']='1'; q.events.append('close'); q.step(3); q.run(P); q.step(16); assert q.view['opt']['switch']=='Show Folders'      # both: folders first
q.events.append('close'); q.step(3); q.ext['page']='categories'; q.run('PluginPicker_Settings.lua'); q.step(3); q.hit('Show Folders button'); assert q.ext['switch']=='0'; q.keys=[27]; q.step(2); q.run(P); q.step(16); assert q.view['opt']['switch']==''; q.ext.pop('switch')
os.remove('/tmp/rp/reaper-fxfolders.ini'); q.events.append('close'); q.step(3); q.run(P); q.step(16); assert q.view['opt']['switch']==''
# Instruments: categories of their own, off until they are switched on in Settings
IF=[('VST3i: Syn (M)','syn.vst3'),('VST3i: Samp (M)','samp.vst3'),('VST3i: Drum (M)','drum.vst3'),('VST3i: Plain (M)','plain.vst3'),('VST3i: Tagless (M)','tagless.vst3'),('VST3i: Arp (M)','arp.vst3'),('VST3: Ef (M)','ef.vst3'),('VST3: Fx Midi (M)','fxmidi.vst3'),('VST3: No (M)','no.vst3')]
IT={'syn.vst3':'Synth','samp.vst3':'Sampler|Synth','drum.vst3':'Drums','plain.vst3':'Instrument','arp.vst3':'MIDI','ef.vst3':'EQ','fxmidi.vst3':'MIDI'}
def inst(dirs=None,**ext):
    install(); open(TAGS,'w').write('[category]\n'+''.join('%s=%s\n'%t for t in IT.items())); os.makedirs(D,exist_ok=True)
    if dirs: write_folders(dirs)
    q=Sim(vw=2880,vh=1800); q.fx=IF; q.ext.update(ext); wire(q); return q
def look(q): q.run(P); q.step(16); v=q.view; q.events.append('close'); q.step(20); return v
def bar(v): return [c for c in v['cats']['inst']+v['cats']['fx'] if c]
def C1(v): return {n:f['cats'] for n,f in v['fx'].items()}
q=inst(); v=look(q); assert v['cats']=={'inst':['Instruments'],'fx':['EQ','MIDI','Other'],'allinst':['Instruments'],'allfx':['EQ','MIDI','Other']} and C1(v)['Syn']=='Instruments',v['cats']
ON=dict(Syn='Instruments|Synth',Samp='Instruments|Sampler|Synth',Drum='Instruments|Drums',Plain='Instruments|Other',Tagless='Instruments|Other',Arp='Instruments|MIDI',Ef='EQ',No='Other'); ON['Fx Midi']='MIDI'
q=inst(instcats='1'); v=look(q); assert C1(v)==ON and v['cats']=={'inst':['Drums','MIDI','Sampler','Synth','Other'],'fx':['EQ'],'allinst':['Drums','MIDI','Sampler','Synth','Other'],'allfx':['EQ','MIDI','Other']},v['cats']
# each kind has its own list of categories: a name both use can be off for one of them
v=look(inst(instcats='1',instmode='1',insthide='MIDI|Drums|EQ|Other')); assert v['cats']['inst']==['Sampler','Synth'] and v['cats']['fx']==['EQ','MIDI','Other'] and C1(v)['Plain']=='Instruments' and C1(v)['Arp']=='Instruments' and C1(v)['Fx Midi']=='MIDI' and C1(v)['Drum']=='Instruments|Drums'
v=look(inst(instcats='1',catmode='1',cathide='MIDI|Synth|Other')); assert v['cats']['inst']==['Drums','MIDI','Sampler','Synth','Other'] and v['cats']['fx']==['EQ'] and C1(v)['No']=='' and C1(v)['Fx Midi']=='' and C1(v)['Arp']=='Instruments|MIDI'
v=look(inst(instmode='1',insthide='Synth',catmode='1',cathide='Instruments|EQ')); assert v['cats']['inst']==['Instruments'] and v['cats']['fx']==['MIDI','Other']
# with folders: a folder is a folder, whatever is in it; without REAPER's categories there are only folders
F=[('Live',[('syn.vst3',3),('ef.vst3',3)]),('synth',[('samp.vst3',3)])]
v=look(inst(F,instcats='1',folders='1')); assert v['cats']['inst']==['Synth','Drums','MIDI','Sampler','Other'] and v['cats']['fx']==['Live','EQ'] and C1(v)['Syn']=='Instruments|Synth|Live' and C1(v)['Samp']=='Instruments|Sampler|Synth',(v['cats'],C1(v))
v=look(inst(F,instcats='1',folders='1',native='0')); assert v['cats']['inst']==['Instruments'] and v['cats']['fx']==['Live','synth','Other'] and C1(v)['Drum']=='Instruments',v['cats']
os.remove('/tmp/rp/reaper-fxfolders.ini')
# a folder called "Instruments" is there next to all the instruments, a folder in the order the user gave it stays before the categories
F=[('Zz',[('ef.vst3',3)]),('instruments',[('syn.vst3',3),('no.vst3',3)]),('Aa',[('ef.vst3',3)])]
for cat in ('0','1'):
    q=inst(F,instcats='0',folders='1',native=cat); v=look(q); assert v['cats']['inst']==['All Instruments'] and v['cats']['fx'][:3]==['Zz','instruments','Aa'] and C1(v)['Syn']=='All Instruments|instruments' and C1(v)['Drum']=='All Instruments' and 'instruments' in C1(v)['No'].split('|'),(v['cats'],C1(v))
q.ext['native']='0'; q.run(P); q.step(16); q.events.append('cat\t'+q.view['fx']['Drum']['uid']+'\tAll Instruments'); q.step(3); assert '\tInstruments\t' in open(D+'plugins.tsv').read() and q.view['fx']['Drum']['cats']=='All Instruments'; q.events.append('close'); q.step(20)
os.remove('/tmp/rp/reaper-fxfolders.ini'); v=look(q); assert v['cats']['inst']==['Instruments'] and C1(v)['Drum']=='Instruments'
v=look(inst(F,instcats='1',folders='1',catorder='MIDI|EQ|Drums')); assert bar(v)[:4]==['Zz','instruments','Aa','MIDI'],bar(v)
q=inst(F,folders='1',native='0',instcats='0'); q.ext['page']='categories'; q.run('PluginPicker_Settings.lua'); q.step(3); q.pick('Only selected'); q.hit('All categories'); q.step(2); q.shot('/tmp/instdir.png'); q.hit('instruments'); q.keys=[27]; q.step(2); assert q.ext['cathide']=='instruments' and read_view(D+'view.tsv')['cats']['fx'][:2]==['Zz','Aa'] and read_view(D+'view.tsv')['cats']['inst']==['All Instruments']
os.remove('/tmp/rp/reaper-fxfolders.ini')
# the last list is there at once, and the plugins are read in small parts behind it. Nothing moves when nothing is new
q=inst(); look(q); n=[0]; real=q.r_time_precise; enum=q.r_EnumInstalledFX
def slow(i): n[0]+=1; q.now+=.003; return enum(i)
q.r_EnumInstalledFX=slow; fresh=[]; q.run(P); R0=q.L.globals().reaper; re0=R0.PluginPicker_ViewRefresh; R0.PluginPicker_ViewRefresh=lambda f: (fresh.append(1),re0(f))[1]
assert q.open and len(q.view['fx'])==9 and n[0]==0; q.step(11); k=n[0]; assert 0<k<9,k; q.step(12); assert n[0]==10 and not fresh,(n,fresh); q.events.append('close'); q.step(20)
n[0]=0; q.fx=IF[1:]; q.run(P); R0=q.L.globals().reaper; re1=R0.PluginPicker_ViewRefresh; R0.PluginPicker_ViewRefresh=lambda f: (fresh.append(1),re1(f))[1]; assert len(q.view['fx'])==9; q.step(25); assert len(fresh)==1 and len(q.view['fx'])==8      # a plugin is gone
q.events.append('close'); q.step(20); n[0]=0; q.run(P); q.step(2); assert n[0]==0; q.events.append('fav\t'+q.view['fx']['Samp']['uid']); q.step(2); assert n[0]>8 and q.view['fx']['Samp']['fav']=='1'; q.events.append('close'); q.step(20)      # a click does not wait for it
del q.r_EnumInstalledFX
# the color of folders: there only with folders
q=inst(F,instcats='0',folders='0'); q.ext['page']='categories'; q.run('PluginPicker_Settings.lua'); q.step(3); assert not q.sees('Folder color'); q.hit('Include User Folders'); q.step(2); q.pick('Green'); q.hit('White'); q.step(2); assert q.ext['dircolor']=='2'; q.keys=[27]; q.step(2); o=read_view(D+'view.tsv')['opt']; assert o['dircolor']=='7fdc9c' and o['dirs']=='Zz|instruments|Aa',o
q.run(P); assert q.view['opt']['dirs']=='Zz|instruments|Aa'; q.step(16); assert q.view['opt']['dirs']=='Zz|instruments|Aa'; q.events.append('close'); q.step(20); os.remove('/tmp/rp/reaper-fxfolders.ini'); assert look(q)['opt']['dirs']==''
# right-click: kept apart from what was chosen while instruments had one category
q=inst(); q.run(P); q.step(16)
def ev(*a): q.events.append('\t'.join([a[0],q.view['fx'][a[1]]['uid'],*a[2:]])); q.step(12); return C1(q.view)
assert ev('cat','Syn','Mine')['Syn']=='Mine' and q.view['cats']['fx']==['EQ','MIDI','Mine','Other']; q.events.append('close'); q.step(20)
q.ext['instcats']='1'; q.run(P); q.step(16); assert C1(q.view)['Syn']=='Instruments|Mine' and 'Mine' in q.view['cats']['inst']; assert ev('cat','Syn','Drums')['Syn']=='Instruments|Mine|Drums' and ev('cat','Samp','Synth')['Samp']=='Instruments|Sampler' and ev('cat','Drum','Drums')['Drum']=='Instruments|Other' and ev('cat','Samp','Other')['Samp']=='Instruments|Other' and ev('cat','Samp','Sampler')['Samp']=='Instruments|Sampler'
q.inp='Keys; Instruments'; assert ev('custom','Syn','all','0','')['Syn']=='Instruments|Keys' and q.preset=='Mine; Drums'; ev('custom','Plain','all','0',''); assert q.preset=='Instruments'
q.events.append('close'); q.step(20); q.ext['instcats']='0'; v=look(q); assert C1(v)['Syn']=='Mine' and C1(v)['Samp']=='Instruments'; q.ext['instcats']='1'; q.run(P); q.step(16); assert ev('auto','Syn')['Syn']=='Instruments|Synth'; q.events.append('close'); q.step(20)
# all of them switched off: none is shown. No instrument in a category yet: Instruments stays
v=look(inst(instcats='1',instmode='1',insthide='Drums|MIDI|Other|Sampler|Synth')); assert v['cats']['inst'] in ([],['']) and v['cats']['fx']==['EQ','MIDI','Other'] and len(v['fx'])==9
q=inst(instcats='1'); open(TAGS,'w').write('[category]\nef.vst3=EQ\nplain.vst3=Instrument\n'); v=look(q); assert v['cats']=={'inst':['Instruments'],'fx':['EQ','Other'],'allinst':['Instruments'],'allfx':['EQ','Other']},v['cats']
def found(q): q.hit('Previews'); n=int([w[0] for w in q.words[-1] if ' captured' in w[0]][0].split()[2]); q.hit('Plugins'); q.step(2); return n
# formats: instruments are switched on their own. Until then they follow the effects, as before
IG=[('VST3i: A (M)','a.vst3'),('VST3: B (M)','b.vst3'),('VSTi: C (M)','c.vst'),('VST: D (M)','d.vst'),('CLAPi: E (M)','e.clap'),('CLAP: F (M)','f.clap')]
def fm(**ext): q=inst(**ext); q.fx=IG; return ''.join(sorted(look(q)['fx']))
assert [fm(),fm(vst2='1'),fm(vst3='0',vst2='1'),fm(vst3i='0'),fm(vst3='0',vst3i='1',clap='1'),fm(vst2='1',vst2i='0'),fm(vst2i='1')]==['AB','ABCD','CD','B','AEF','ABD','ABC']
q=inst(vst2='1'); q.fx=IG; q.ext['page']='plugins'; q.run('PluginPicker_Settings.lua'); q.step(3); assert q.sees('VST3i') and q.sees('VSTi') and found(q)==4; q.shot('/tmp/formats.png')
def flip(l): q.step(2); x,y=q.at(l); q.click(q.win[1]-60,y); q.step(3)
flip('VST3'); assert (q.ext['vst3'],q.ext['vst3i'])==('0','1') and found(q)==3; flip('VST2'); assert (q.ext['vst2'],q.ext['vst2i'])==('0','1') and found(q)==2; flip('VSTi'); flip('VST3i'); assert (q.ext['vst3i'],q.ext['vst2i'])==('0','0') and found(q)==0
def mi(system='macOS-arm64',page='instruments',**ext): q=inst(instcats='1',**ext); q.system=system; q.ext['page']=page; q.run('PluginPicker_Categories.lua'); q.step(4); return q
# the order of the categories: dragged in Manage, or from the alphabet
def left(q): return [t for t,x,y in sorted((w for w in q.words[-1] if w[1]<150*q.scale and 60*q.scale<w[2]<590*q.scale),key=lambda w:w[2]) if t!='No category']
def row(q,l,d=0): x,y=q.at(l,cat=True); return x,y+d
def sort(q,l): q.pick(l); q.hit('Sort By'); q.step(2)
q=mi('macOS-arm64',''); assert left(q)==['Drums','MIDI','Sampler','Synth','EQ','Instrument'] or left(q)==['Drums','Instrument','MIDI','Sampler','Synth','EQ'],left(q)
q.drag('EQ',row(q,'Drums',-8),shot='/tmp/order.png'); assert left(q)[:2]==['EQ','Drums'] and q.sees('Moved EQ') and not q.ext.get('catorder'); q.drag('Synth',row(q,'MIDI',9)); assert left(q).index('Synth')==left(q).index('MIDI')+1
q.hit('Save'); assert q.ext['catorder'].startswith('EQ|Drums') and bar(read_view(D+'view.tsv'))==['EQ','Drums','MIDI','Synth','Sampler','Other'],(q.ext['catorder'],bar(read_view(D+'view.tsv'))); assert bar(look(q))==['EQ','Drums','MIDI','Synth','Sampler','Other']
# a category that is new since then comes after the one before it in the alphabet
open(TAGS,'a').write('no.vst3=Echo\n'); v=look(q); assert bar(v)==['EQ','Drums','Echo','MIDI','Synth','Sampler','Other'],bar(v)
# instruments only: the effects stay where they are; back to the alphabet there leaves the order of the effects
q.ext['page']='instruments'; q.run('PluginPicker_Categories.lua'); q.step(4); sort(q,'Z to A'); assert q.lastmenu.endswith('!Your own order') and q.sees('Categories from Z to A'); assert [c for c in left(q) if c!='Instrument']==['Synth','Sampler','MIDI','Drums']; sort(q,'A to Z'); assert '!Z to A' in q.lastmenu; q.hit('Save'); assert bar(look(q))==['EQ','Drums','Echo','MIDI','Sampler','Synth','Other'],bar(look(q))
# rename keeps the place, and the menu brings the alphabet back for all
q.ext['page']=''; q.run('PluginPicker_Categories.lua'); q.step(4); at=left(q).index('EQ'); q.inp='Zeta'; q.pick('Rename…'); q.hit('EQ',cat=True,btn=2); q.step(2); assert left(q).index('Zeta')==at; sort(q,'A to Z'); q.hit('Save'); assert q.ext['catorder']=='' and bar(look(q))==['Drums','MIDI','Sampler','Synth','Other','Echo','Zeta'],bar(look(q))
q.run('PluginPicker_Categories.lua'); q.step(4); sort(q,'Z to A'); q.hit('Save'); assert q.ext['catorder']=='|desc' and bar(look(q))==['Synth','Sampler','MIDI','Drums','Other','Zeta','Echo']
q.run('PluginPicker_Categories.lua'); q.step(4); q.drag('Synth',(600,300)); assert left(q)[0]=='Synth' and q.ext['catorder']=='|desc'; q.keys=[27]; q.step(2); assert q.dead      # let go elsewhere: nothing happens
# instruments in one category: the same for the effects
q=inst(); q.run('PluginPicker_Categories.lua'); q.step(4); q.drag('MIDI',row(q,'EQ',-8)); q.hit('Save'); assert bar(look(q))==['Instruments','MIDI','EQ','Other']
for sy in ('Win64','Other'): q=mi(sy,''); q.shot('/tmp/order_%s.png'%sy)
# which category it opens with, and whether All is there. What is gone or empty is sorted out by the extension
def opts(v): return v['opt']['home'],v['opt']['noall']
assert opts(look(inst()))==('all','0') and opts(look(inst(home='fav',showall='0')))==('fav','1')
q=inst(); q.ext['page']='picker'; q.run('PluginPicker_Settings.lua'); q.step(3); assert q.sees('Show All') and q.sees('Open with') and q.sees('All')
q.pick('Favorites'); q.hit('All'); assert q.ext['home']=='fav' and q.lastmenu.replace('!','')=='All|Favorites|Recent|Instruments|EQ|MIDI|Other'
q.pick('EQ'); q.hit('Favorites'); assert q.ext['home']=='EQ' and q.sees('EQ'); flip('Show All'); assert q.ext['showall']=='0'; q.pick('Recent'); q.hit('EQ'); assert q.ext['home']=='recent' and q.lastmenu.replace('!','')=='Favorites|Recent|Instruments|EQ|MIDI|Other'
q.ext['home']='Gone'; q.step(2); assert q.sees('Instruments'); q.shot('/tmp/home.png'); q.hit('Instrument Categories'); q.hit('Categories for instruments'); q.hit('Picker'); q.step(2); assert q.sees('Drums') and not q.sees('Instruments'); q.keys=[27]; q.step(2); assert opts(read_view(D+'view.tsv'))==('Gone','1')
# its page in Settings
q=inst(); q.ext['page']='categories'; q.run('PluginPicker_Settings.lua'); q.step(3); q.hit('Instrument Categories'); q.step(2); assert not q.sees("REAPER's own categories"); q.shot('/tmp/inst0.png'); q.hit('Categories for instruments'); q.step(2); assert q.ext['instcats']=='1' and q.sees("REAPER's own categories"); q.pick('Only selected'); q.hit('All categories'); q.step(2); q.hit('Synth'); q.step(2); assert q.ext['insthide']=='Synth' and 'cathide' not in q.ext and not q.sees('EQ'); q.shot('/tmp/inst1.png')
q.keys=[27]; q.step(2); v=read_view(D+'view.tsv'); assert v['cats']['inst']==['Drums','MIDI','Sampler','Other']
q.ext['page']='instruments'; q.run('PluginPicker_Settings.lua'); q.step(3); q.hit('Select none'); assert q.ext['insthide']=='Drums|MIDI|Other|Sampler|Synth'; q.hit('Select all'); assert q.ext['insthide']==''; q.hit('Manage…'); assert q.cmds[-1].endswith('Categories.lua') and q.ext['page']=='instruments'
def down(q): q.G.mouse_x=1000; q.G.mouse_wheel=-9000; q.step(9)
# the font: default, then one of the system, in every window and in the picker; one that was removed falls back
for sy,heavy in (('macOS-arm64','Lato Bold'),('Win64','Lato'),('Other','Lato')):
    q=inst(); q.system=sy; assert look(q)['opt']['font']==''
    q.ext['page']='picker'; q.run('PluginPicker_Settings.lua'); q.step(3); down(q); usual=q.fonts[1]; assert q.sees('Default'); q.hit('Choose…'); q.step(3); q.shot('/tmp/font1_%s.png'%sy[:3]); assert q.sees('DejaVu Serif') and q.sees('Search 6 fonts')
    q.type('la'); assert q.sees('Lato') and not q.sees('Carlito'); q.hit('Lato'); q.step(2); assert q.ext['font']=='Lato' and q.fonts[1][2]=='Lato' and q.fonts[2][2]==heavy and bool(q.fonts[2][1])==(heavy=='Lato'),q.fonts
    q.keys=[27]; q.step(2); assert not q.dead and q.sees('Carlito'); q.shot('/tmp/font2_%s.png'%sy[:3]); q.keys=[1685026670]; q.step(3); assert q.ext['font']=='Zed Mono'; q.keys=[30064]; q.step(3); assert q.ext['font']=='Lato'; q.hit('Done'); q.step(2); assert q.sees('Lato') and q.sees('Preview size') and not q.sees('Carlito'); q.shot('/tmp/font3_%s.png'%sy[:3])
    q.hit('Choose…'); q.hit('Picker'); q.step(2); assert q.sees('Preview size'); q.hit('Choose…'); q.hit('Previews'); q.step(2); assert q.sees('Missing previews'); q.hit('Picker'); q.step(2); assert q.sees('Open with'); q.keys=[27]; q.step(2); assert q.dead
    assert look(q)['opt']['font']=='Lato'; q.run('PluginPicker_Categories.lua'); q.step(4); assert q.fonts[1][2]=='Lato'; q.keys=[27]; q.step(2)
    q.ext['font']='Gone'; q.ext['page']='picker'; q.run('PluginPicker_Settings.lua'); q.step(3); assert q.fonts[1]==usual; down(q); q.hit('Choose…'); q.type('defa'); q.hit('Default'); assert q.ext['font']==''; q.keys=[13]; q.step(2); q.keys=[27]; q.step(2)
Sim.r_PluginPicker_Fonts,f=None,Sim.r_PluginPicker_Fonts; q=inst(font='Lato'); q.ext['page']='picker'; q.run('PluginPicker_Settings.lua'); q.step(3); down(q); assert any('Restart REAPER' in w[0] for w in q.words[-1]); q.hit('Choose…'); assert q.sees('Preview size'); Sim.r_PluginPicker_Fonts=f      # new scripts, extension not loaded yet
# Manage from there: instruments only. A category effects have too keeps them
for system in ('macOS-arm64','Win64','Other'):
    q=mi(system); assert q.sees('All instruments') and not q.sees('Ef') and not q.sees('EQ') and q.sees('Tagless') and q.sees('Drums'); q.hit('Drums',cat=True); q.drag('Tagless',(400,400),shot='/tmp/minst_%s.png'%system[:3]); assert q.sees('Added to Drums: 1 plugin')
    q.hit('Save'); assert 'tagless.vst3=Drums' in tags() and q.cmds[-1].endswith('Settings.lua')
q=mi(); q.inp='Arps'; q.pick('Rename…'); q.hit('MIDI',cat=True,btn=2); q.hit('Save'); assert 'arp.vst3=Arps\n' in tags() and 'fxmidi.vst3=MIDI\n' in tags(),tags()
q=mi(); q.pick('Delete'); q.hit('MIDI',cat=True,btn=2); q.hit('Synth',cat=True,btn=2); q.hit('Save'); assert 'arp.vst3=\n' in tags() and 'fxmidi.vst3=MIDI\n' in tags() and 'samp.vst3=Sampler\n' in tags(),tags()
q=mi(); q.inp='eq'; q.pick('New category with this plugin…'); q.hit('Tagless',btn=2); assert q.sees('EQ'); q.hit('Save'); assert 'tagless.vst3=EQ\n' in tags()
# "Show in Picker" there, and in the window for everything, where it counts for both kinds
q=mi(cathide='EQ'); q.hit('MIDI',cat=True); q.hit('Show in Picker'); q.hit('Instrument',cat=True); q.hit('Show in Picker'); assert any('under Other' in w[0] for w in q.words[-1]); q.hit('Save'); assert (q.ext['insthide'],q.ext['instmode'],q.ext['cathide'],q.ext.get('catmode'))==('MIDI','1','EQ',None),q.ext
q=mi(page=''); assert q.sees('All plugins') and q.sees('Ef'); q.hit('MIDI',cat=True); q.hit('Show in Picker'); q.hit('Synth',cat=True); q.hit('Show in Picker'); q.hit('Save'); assert (q.ext['insthide'],q.ext['cathide'],q.ext['instmode'],q.ext['catmode'])==('MIDI|Synth','MIDI','1','1'),q.ext
# the first instrument on a track: all MIDI inputs
SY,EF=('VST3i: Sy (M)','sy.vst3'),('VST3: Ef (M)','ef.vst3')
def put(what='Sy',chain=None,newtrack=0,ext={},default={},**track):
    global last; install(); q=Sim(vw=2880,vh=1800); wire(q); q.fx=[SY,EF]; q.tracks=[dict({'name':'A','sel':not newtrack,'fx':[]},**track)]; q.ptracks={'P0':q.tracks}; q.ext.update(ext); q.trackdef=default; q.ext.update({'notrack':'1'} if newtrack else {})
    if chain: q.ext['chain']=chain
    last=q
    q.run(P); q.step(16); q.events.append('add\t'+q.view['fx'][what]['uid']+'\t0'); q.step(200); t=q.tracks[-1]; return t.get('I_RECINPUT',0),t.get('I_RECARM',0),t.get('I_RECMON',0),len(t['fx']),len(q.tracks)
assert put()==(6112,0,0,1,1) and put('Ef')==(0,0,0,1,1) and put(I_RECINPUT=-1)[0]==6112 and put(I_RECINPUT=4096+32)[0]==4128 and put(I_RECINPUT=1024)[0]==6112
assert put(I_RECARM=1)==(0,1,0,1,1) and put(fx=[SY[0]])[0]==0 and put(newtrack=1,ext={'notrack':'1'})==(6112,0,0,1,2)
assert put(ext={'midiin':'0'})[0]==0 and put(ext={'midiin':'2'})==(6112,1,1,1,1) and put(ext={'midiin':'2'},I_RECINPUT=4128)[:3]==(4128,1,1) and put(ext={'midiin':'2'},I_RECARM=1)[:3]==(0,1,0)
def auto(**k): r=put(ext={'midiin':'3'},**k); return r[:3]+(last.tracks[-1].get('B_AUTO_RECARM',0),)
assert auto()==(6112,1,1,1) and auto(I_RECINPUT=4128,I_RECARM=1,I_RECMON=2)==(4128,1,2,1) and auto(I_RECARM=1)==(0,1,0,0)      # monitoring chosen before stays, a track about to record audio too
assert auto(chain='FX: Track 1 "A"',sel=False)==(6112,0,1,1) and auto(what='Ef')[3]==0
N=dict(newtrack=1,default={'B_AUTO_RECARM':1})      # tracks that are armed by REAPER's own "automatic record-arm", already on by default
assert auto(newtrack=1)==(6112,1,1,1) and auto(**N)==(6112,1,1,1) and put(ext={'midiin':'2'},**N)[:3]==(6112,1,1) and last.tracks[-1]['B_AUTO_RECARM']==1 and put(**N)[:3]==(6112,1,0)
assert put(ext={'midiin':'2'},chain='FX: Track 1 "A"',sel=False,B_AUTO_RECARM=1)[:3]==(6112,1,1) and last.tracks[0]['B_AUTO_RECARM']==1 and auto(B_AUTO_RECARM=1)==(6112,1,1,1)
assert put(chain='FX: Track 1 "A"')==(6112,0,0,1,1) and put(chain='FX: Track 1 "A" (input FX chain)')[0]==0,put(chain='FX: Track 1 "A"')
# no track selected: effects and instruments apart. Up to 1.5.3 it was one setting, which counts until the second one is set
def none(what,**ext):
    install(); q=Sim(vw=2880,vh=1800); wire(q); q.fx=[SY,EF]; q.tracks=[{'name':'A','sel':False,'fx':[]}]; q.ptracks={'P0':q.tracks}; q.ext.update(ext); q.run(P); q.step(16); t=q.target; q.events.append('add\t'+q.view['fx'][what]['uid']+'\t0'); q.step(60); return len(q.tracks),t
assert none('Sy')==none('Ef')==(1,'') and none('Sy',notrack='1')==none('Ef',notrack='1')==(2,'Add to: new track')
assert none('Sy',notrackinst='1')==(2,'Add instruments to: new track') and none('Ef',notrackinst='1')[0]==1 and none('Sy',notrack='1',notrackinst='0')==(1,'Add FX to: new track') and none('Ef',notrack='1',notrackinst='0')[0]==2
settings('picker'); s.pick('All MIDI inputs, armed'); s.hit('All MIDI inputs'); assert s.ext['midiin']=='2'; s.pick('All MIDI inputs, armed when selected'); s.hit('All MIDI inputs, armed'); assert s.ext['midiin']=='3'; s.step(2); s.shot('/tmp/midi.png'); s.keys=[27]; s.step(2); s.ext.pop('midiin')
# 32-bit and bridged plugins: names, a window outside of REAPER, a window that never comes
def scan(fx,system='Win64',steps=700,**k):
    install(); q=Sim(vw=2880,vh=1800); q.system=system; wire(q); q.fx=fx; q.tried=[]; q.ext.update(vst2='1'); q.projects=['P0']; q.cur=0
    for a,b in k.items(): setattr(q,a,b)
    q.run('PluginPicker_Scan.lua'); q.step(3); q.hit('Start'); q.step(steps); return q
def row(n): return next((l.rstrip('\n').split('\t') for l in open(D+'plugins.tsv') if l.startswith(n+'\t')),None)
OLD=('VST: Old (Maker) (x86)','old.dll')
q=scan([OLD]); m=row('old__maker'); assert m and m[7]=='' and m[8:10]==['600','400'] and os.path.exists(T+'old__maker.png'),m
q=scan([OLD],failwin=True,bridged=(3,None)); m=row('old__maker'); assert m[7]=='' and m[8:10]==['500000','300000'] and not hasattr(q,'captured') and q.sees('Done'),m
q=scan([OLD],bridged=(1,'Old')); m=row('old__maker'); assert m[8]=='600' and not hasattr(q,'looks')      # embedded in the window of REAPER
q=scan([OLD],failwin=True); assert row('old__maker')[7]=='failed' and q.sees('Old: no window'),row('old__maker')
q=scan([OLD],failwin=True,bridged=(1,None),system='Other'); assert row('old__maker')[7]=='failed' and not hasattr(q,'looks')
q=scan([OLD],failwin=True,bridged=(3,None),system='macOS-arm64'); m=row('old__maker'); assert m[7]=='' and m[8:10]==['600000','400000'] and q.modes==['look']*3+['take'],(m,q.modes)
# added from the picker, and "Update Preview", which waits for Capture
for system in ('macOS-arm64','Win64'):
    q=Sim(vw=2880,vh=1800); q.system=system; wire(q); q.fx=[OLD]; q.ext.update(vst2='1',stock='1'); q.failwin=True; q.bridged=(1,None); q.tracks=[q.track('V')] if hasattr(q,'track') else q.tracks; [os.remove(T+f) for f in os.listdir(T)]; open(D+'plugins.tsv','w').write('')
    q.run(P); q.step(16); q.events.append('add\told__maker\t0'); q.step(200); assert os.path.exists(T+'old__maker.png') and row('old__maker')[8] in ('600000','500000') and row('old__maker')[5]=='1',row('old__maker')
    q.ext['retake']='old__maker'; q.projects=['P0']; q.cur=0; q.run('PluginPicker_Scan.lua'); q.step(120); v=row('old__maker')[10]; assert q.sees('Capture'),q.words[-1]; q.hit('Capture'); q.step(40); assert int(row('old__maker')[10])==int(v)+1 and q.sees('Preview updated. Capture again or press Done.')
NEW=('VST: Old (Maker)','old.dll'); q=scan([NEW,OLD]); assert q.tried==['VST: Old (Maker)'],q.tried
# not found by its name: other names, and only when it is the same file
q=scan([OLD,('VST: Old School (Maker)','other.dll')][:1],fails={OLD[0]},fuzzy={'VST2:Old (Maker)':OLD[0]}); assert q.tried[:3]==[OLD[0],'old.dll','VST2:Old (Maker)'] and row('old__maker')[8]=='600',q.tried
q=scan([OLD,('VST3: Older (Maker)','older.vst3')],fails={OLD[0]},fuzzy={'VST2:Old':'VST3: Older (Maker)'},steps=900); assert row('old__maker')[7]=='failed' and row('older__maker')[8]=='600' and any(l[1]=='VST3: Older (Maker)' for l in adds(q))
# a picture chosen by hand: from the menu, for a plugin that does not open, and safe from Recapture all
fakeimg('x','/tmp/own_s.png','/tmp/own.png')
q=Sim(vw=2880,vh=1800); q.system='Win64'; wire(q); q.fx=[OLD]; q.ext.update(vst2='1',retake='old__maker'); q.fails={OLD[0]}; q.projects=['P0']; q.cur=0; q.run('PluginPicker_Scan.lua'); q.step(30); assert q.sees('Could not open Old') and not q.sees('Capture')
q.hit('Choose Picture…'); assert row('old__maker')[7]=='failed'; q.picked='/tmp/none.png'; q.hit('Choose Picture…'); assert 'could not be read' in q.box; q.picked='/tmp/own.png'; q.hit('Choose Picture…'); m=row('old__maker'); assert m[7:12]==['','800000','400000',m[10],'1'],m
q.shot('/tmp/choose.png'); q.hit('Close'); assert q.cmds[-1].endswith('PluginPicker.lua')
q=Sim(vw=2880,vh=1800); wire(q); q.fx=[OLD,('VST3: Two (M)','two.vst3')]; q.ext.update(vst2='1',scan_all='1'); q.projects=['P0']; q.cur=0; q.run('PluginPicker_Scan.lua'); q.step(3); assert q.sees('Plugins without a preview: 1'); q.hit('Start'); q.step(500); assert row('two__m')[8]=='600' and row('old__maker')[8]=='800000'
q.picked=None; q.run(P); q.step(16); q.picked='/tmp/own.png'; n=int(q.view['fx']['Two']['ver'] if 'ver' in q.view['fx']['Two'] else 0); q.events.append('picture\t'+q.view['fx']['Two']['uid']+'\tall\t30\ttw'); q.step(3); assert q.open and row('two__m')[8]=='800000' and q.view['opt']['query']=='tw' and q.view['opt']['offset']=='30'
q.events.append('delprev\t'+q.view['fx']['Two']['uid']); q.step(3); assert not os.path.exists(T+'two__m.png') and row('two__m')[11]==''
# ReaPack on Linux cannot check checksums
import subprocess
os.makedirs('/tmp/ix',exist_ok=True); [open('/tmp/ix/'+n,'w').write('x') for n in ('reaper_pluginpicker.dylib','reaper_pluginpicker-x64.dll','reaper_pluginpicker-x86_64.so','reaper_pluginpicker-aarch64.so')]
sys.path.insert(0,os.path.dirname(HERE)+'/tools'); import index; open('/tmp/ix/index.xml','w').write('<index version="1" name="x"><category name="Extensions"><reapack name="PluginPicker.ext" type="extension"><version name="0.9"><source file="a" hash="12200">u</source></version></reapack></category></index>')
index.add('9.9','notes','abc','/tmp/ix','/tmp/ix/index.xml'); x=open('/tmp/ix/index.xml').read(); assert 'hash=' not in x and '/abc/Extensions/PluginPicker/core.lua' in x and 'name="0.9"' in x
print('ALL OK')
