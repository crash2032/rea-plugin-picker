"""The controller script against a stand-in for REAPER and for the overlay (the overlay itself is tested in REAPER)."""
from helpers import *
install(); s=Sim(vw=1440,vh=900); wire(s); P='PluginPicker.lua'
def go(): s.log.clear(); s.events=[]; s.said=s.box=None; s.run(P); s.step(2); assert s.open
def send(ev,name=None,*a,n=12): s.events.append('\t'.join([ev]+([s.view['fx'][name]['uid']] if name else [])+[str(x) for x in a])); s.step(n)
def over(): s.step(3); assert s.dead and not s.open
def cats(n='HardStop'): return s.view['fx'][n]['cats']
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
send('cat','HardStop','Tape'); assert cats()=='Tape'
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
s.ext['chain']='FX: Track 77'; go(); assert '77' not in s.target; s.events.append('close'); over(); s.tracks[0]['name']='Vocal'
# a plugin that does not load
s.tracks[0]['sel']=True; s.fails={f[0] for f in s.fx}; go(); send('add','TDR Nova',0); assert s.box and not s.open; over(); s.fails=set()
# removed from disk: gone from the list
p=next(i for f,i in s.fx if 'HardStop' in f); shutil.rmtree(p); go(); assert 'HardStop' not in s.view['fx']; os.makedirs(p); s.events.append('close'); over()
# other windows
for ev,f in (('settings','Settings'),('scan','Scan')): go(); s.events.append(ev); over(); assert s.cmds[-1].endswith(f+'.lua')
go(); send('retake','HardStop','Clipper',60,'x'); over(); assert s.ext['retake'] and s.ext['view']=='Clipper\n60\nx'; del s.ext['retake']
go(); assert s.view['opt']['filter']=='Clipper' and s.view['opt']['offset']=='60' and 'view' not in s.ext; s.events.append('close'); over()
s.run('PluginPicker_Settings.lua'); s.step(3); s.shot('/tmp/settings.png'); n=len(s.exec); s.click(150,624); assert s.exec[n:]==['/usr/bin/open https://abyss-prod.com/'] and s.cursor==32649; s.click(200,428); assert s.ext['notrack']=='1',s.ext; s.shot('/tmp/settings.png'); s.click(60,428); assert s.ext['notrack']=='0'; s.click(280,488); assert s.ext['fxbutton']=='2',s.ext; s.step(2); s.shot('/tmp/settings2.png'); s.click(50,488); assert s.ext['fxbutton']=='0'; s.click(150,488); assert s.ext['fxbutton']=='1'; s.run('PluginPicker_Scan.lua'); s.step(9)
# REAPER goes down while a plugin loads: that plugin is left out, the recapture goes on with the rest
s.ext['scan_all']='1'; s.run('PluginPicker_Scan.lua'); s.step(3); s.click(445,388); s.step(400)
j=open(D+'scan-now.txt').read(); rest=open(D+'scan-rest.txt').read().split(); assert j and rest and j not in rest
had=[l[1] for l in s.log if l[0]=='add']; s.new(); s.projects=['P0']; s.cur=0; s.tracks=s.ptracks['P0']; s.log.clear()
s.run('PluginPicker_Scan.lua'); s.step(3); assert not os.path.exists(D+'scan-rest.txt') and [l for l in open(D+'plugins.tsv') if l.startswith(j+'\t')][0].split('\t')[7].strip()=='crashed'; s.shot('/tmp/scan.png')
s.click(445,388); s.step(12); assert open(D+'scan-now.txt').read()==rest[0],(open(D+'scan-now.txt').read(),rest[:2])
s.ext.pop('scan_all',None); s.click(445,388); s.step(3); assert not os.path.exists(D+'scan-now.txt') and not os.path.exists(D+'scan-rest.txt')
s.ext['scan_all']='1'; s.run('PluginPicker_Scan.lua'); s.step(3); s.click(445,388); s.step(12); assert open(D+'scan-now.txt').read()!=j and j not in open(D+'scan-rest.txt').read().split(); s.click(445,388); s.step(3)
# REAPER start: pictures only
s.open=False; s.ext['preload']='1'; s.run(P); assert s.preloaded and not s.open and 'preload' not in s.ext
# Windows and Linux: the extension takes the picture, folders cannot be opened as files, sites open differently
for system,cut,opens in (('Win64','27','cmd.exe'),('Other','27','xdg-open')):
    install(); s=Sim(vw=2880,vh=1800); wire(s); s.system=system; s.ext.pop('crop',None); go(); assert s.view['opt']['crop']==cut and len(s.view['fx'])>50
    send('add','HardStop',0); s.step(200); over(); assert s.captured=='hwnd' and not any('capture.sh' in c for c in s.exec) and len(os.listdir(D+'thumbs'))==2
    s.run('PluginPicker_Settings.lua'); s.step(3); s.click(150,624); assert opens in s.exec[-1]; assert (s.G.w,s.G.h)==(1520,1328),(s.G.w,s.G.h); s.shot('/tmp/settings_win.png')
    # an error in the script while scanning: everything is put away, the plugin is not called crashed
    s.r_PluginPicker_Capture=lambda *a: 1/0; s.projects=['P0']; s.cur=0; s.ext['scan_all']='1'; n=len(s.projects)
    s.run('PluginPicker_Scan.lua'); s.step(3); assert (s.G.w,s.G.h)==(1040,840); s.click(445,388); s.step(400)
    assert [l for l in s.log if l[0]=='console'] and not os.path.exists(D+'scan-now.txt') and not os.path.exists(D+'scan-rest.txt') and s.cur==0
    s.run('PluginPicker_Scan.lua'); s.step(3); assert 'crashed' not in open(D+'plugins.tsv').read()
# "Retry skipped" takes both kinds
s.G.x=0; f=open(D+'plugins.tsv','a'); f.write('hardstop__raytown_productions\t\t\t\t\t\t\tcrashed\n'); f.close()
s.run('PluginPicker_Settings.lua'); s.step(3); s.click(450,587); assert 'crashed' not in open(D+'plugins.tsv').read()
# "Clear previews": the pictures go, everything else stays
T=D+'thumbs/'; os.makedirs(T,exist_ok=True); open(T+'notes.txt','w').write('x')
for n in ('hardstop__raytown_productions','gone__x'): fakeimg(n,T+n+'_s.png',T+n+'.png')
rows=[l.split('\t') for l in open(D+'plugins.tsv').read().split('\n') if l and not l.startswith('hardstop__')]; rows.append(['hardstop__raytown_productions','Clipper','','1','','7','99','failed','500','300','3']); rows.append(['bad__x','','','','','','','crashed','','',''])
open(D+'plugins.tsv','w').write('\n'.join('\t'.join(l) for l in rows)+'\n')
s=Sim(vw=2880,vh=1800); s.system='Other'; s.box=''; wire(s); s.run('PluginPicker_Settings.lua'); s.step(3); s.answer=7; s.click(650,587); assert 'Delete all previews? 4' in s.box or '%d files'%len([f for f in os.listdir(T) if f.endswith('.png')]) in s.box,s.box
assert os.path.exists(T+'hardstop__raytown_productions.png'); s.answer=6; s.click(650,587); assert os.listdir(T)==['notes.txt'],os.listdir(T)
db={l.split('\t')[0]:l.split('\t') for l in open(D+'plugins.tsv').read().split('\n')}; assert db['hardstop__raytown_productions'][1:]==['Clipper','','1','','7','99','','','','4'],db['hardstop__raytown_productions']; assert db['bad__x'][7]=='crashed'
v=[l.split('\t') for l in open(D+'view.tsv') if l.startswith('P\thardstop__')][0]; assert v[6]=='0' and v[10]=='1'; s.box=''; s.click(650,587); assert 'no previews' in s.box
# a plugin that is slow to draw is looked at again, a window that stays empty is not kept as a picture
for blank,want in ((3,'ok'),(10**6,'failed')):
    s=Sim(vw=2880,vh=1800); s.system='Win64'; wire(s); s.fx=s.fx[:0]+[('VST3: Slow (M)','slow.vst3')]; left=[blank]; real=s.r_PluginPicker_Capture
    def cap(*a,left=left,real=real): left[0]-=1; return 'blank' if left[0]>=0 else real(*a)
    s.r_PluginPicker_Capture=cap; s.projects=['P0']; s.cur=0; s.run('PluginPicker_Scan.lua'); s.step(3); s.click(445,388); s.step(900)
    m=[l.split('\t') for l in open(D+'plugins.tsv') if l.startswith('slow__m')]; assert m and (m[0][7]=='failed')==(want=='failed') and os.path.exists(T+'slow__m.png')==(want=='ok'),(want,m,left)
    for f in os.listdir(T): os.remove(T+f) if f.startswith('slow') else None
    open(D+'plugins.tsv','w').write('')
# a small screen: the window stays inside it
s=Sim(vw=1366,vh=768); s.system='Win64'; wire(s); s.run('PluginPicker_Settings.lua'); s.step(3); assert s.G.w<=1346 and s.G.h<=708
# REAPER refuses other types when a script calls a function of an extension
src=open(os.path.dirname(HERE)+'/src/reaper_pluginpicker.cpp').read(); api=re.findall(r'API\("\w+",[^"]+"([^"]+)"\)',src); assert len(api)==10
for d in api:
    ret,types=d.split('\\0')[:2]; assert {ret,*types.split(',')}<={'','void','bool','int','double','const char*','void*'},d

# categories are REAPER's own; one plugin list, tags by file name
def lst(fx,tags,**ext):
    install(); open('/tmp/rp/reaper-fxtags.ini','w').write('[category]\n'+''.join('%s=%s\n'%t for t in tags.items()))
    q=Sim(vw=1440,vh=900); q.fx=fx; q.ext.update(ext); wire(q); q.run(P); q.step(2); return q.view
v=lst([('VST3: B (M)','b.vst3'),('VST3: A Limiter (M)','a.vst3'),('VST3: C (M)','c.vst3'),('VST3i: S (M)','s.vst3'),('VST3i: T (M)','t.vst3')],{'b.vst3':'Zed|My things','a.vst3':'dynamics','s.vst3':'Synth'})
assert v['cats']=={'inst':['Instruments'],'fx':['dynamics','My things','Zed','Other'],'allinst':['Instruments'],'allfx':['dynamics','My things','Zed','Other']},v['cats']
assert {n:f['cats'] for n,f in v['fx'].items()}=={'A Limiter':'dynamics','B':'Zed|My things','C':'Other','S':'Instruments','T':'Instruments'} and v['fx']['S']['kind']=='Synth'
# mono versions, any maker
fx=[('VST3: '+n+' (M)','%d.vst3'%i) for i,n in enumerate(['EQ Mono','EQ Stereo','Comp','Comp Mono','Comp Stereo','Tool (Mono)','Tool (stereo)','Solo Mono','Monolith','Demono'])]
assert set(lst(fx,{'0.vst3':'Kept'})['fx'])=={'EQ','Comp','Comp Stereo','Tool','Solo','Monolith','Demono'} and len(lst(fx,{},mono='0')['fx'])==10
v=lst(fx,{'0.vst3':'Kept'}); assert v['fx']['EQ']['cats']=='Kept'
print('ALL OK')
