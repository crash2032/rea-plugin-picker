"""Stand-in for REAPER and its gfx API: runs the real Lua scripts and draws them with cairo."""
import lupa.lua54 as lupa, cairocffi as cairo, os, re, time, shutil, sys
HERE=os.path.dirname(os.path.abspath(__file__)); U=HERE+'/data/'
def read_view(f):
    v={'opt':{},'cats':{},'fx':{}}
    for l in open(f,encoding='utf-8'):
        c=l.rstrip('\n').split('\t')
        if c[0]=='O': v['opt'][c[1]]=c[2]
        elif c[0]=='C': v['cats'][c[1]]=c[2].split('|')
        else: assert len(c)==17,c; v['fx'][c[2]]=dict(zip('uid name vendor cats inst has w h ver fav hidden uses last small big kind'.split(),c[1:]))
    return v
class Sim:
    def __init__(s, res='/tmp/rp', scale=2, vw=1512, vh=950):
        s.res=res; s.scale=scale; s.vp=(vw,vh); s.now=1000.0; s.ext={}; s.log=[]; s.keys=[]; s.menu=0; s.exec=[]; s.cmds=[]
        s.mpos=(700,400); s.focus=True; s.tracks=[{'name':'Vocal','sel':True,'fx':[]},{'name':'','sel':False,'fx':[]}]; s.trackat=None; s.floating={}; s.failwin=False; s.ov=True
        s.open=False; s.events=[]; s.said=s.target=s.label=s.box=s.preloaded=None
        s.projects=['P0']; s.cur=0; s.ptracks={'P0':s.tracks}; s.fails=set()
        fx=[]
        for l in open(U+'reaper-vstplugins.ini',encoding='utf-8'):
            m=re.match(r'^(.+\.vst3(?:<\d+)?)=[^,]*,([^,]*),(.+)$',l.strip())
            if m:
                n=m[3]; i=n.endswith('!!!VSTi'); n=n.replace('!!!VSTi','')
                fx.append((('VST3i: ' if i else 'VST3: ')+n,'/tmp/vst3/'+m[1]))
        fx+= [('VST: ReaComp (Cockos)','reacomp.vst.dylib'),('AU: AUDelay (Apple)','Apple: AUDelay'),('JS: 3-Band EQ','3band')]
        s.fx=fx
        for n,i in fx:
            if i[0]=='/': os.makedirs(re.sub(r'<.*','',i),exist_ok=True)
    def new(s):
        s.L=lupa.LuaRuntime(unpack_returned_tuples=True); s.dead=False; s.deferred=None; s.atexit=None; s.imgs={}; s.win=None
        L=s.L; g=L.globals()
        g.reaper=L.table(); g.gfx=L.table(); R=g.reaper; G=g.gfx; s.G=G
        for n in dir(s):
            if n.startswith('r_'): R[n[2:]]=getattr(s,n)
            if n.startswith('g_'): G[n[2:]]=getattr(s,n)
        for k in 'x y w h mouse_x mouse_y mouse_cap mouse_wheel mouse_hwheel ext_retina r g b a mode'.split(): G[k]=0
        s.words={}; s.fonts={}; s.font=1; s.cr=None; G.dest=-1; G.mouse_wheel=0
    def run(s,script):
        s.new(); p=s.res+'/Scripts/PluginPicker/'+script; src=open(p).read()
        f=s.L.eval('function(s,n) return assert(load(s,n)) end')(src,'@'+p); f()
    def step(s,n=1,dt=.033):
        for _ in range(n):
            s.now+=dt
            f=s.deferred; s.deferred=None
            if f is None:
                if not s.dead:
                    s.dead=True
                    if s.atexit: s.atexit()
                return False
            s.words={}; f()
        return True
    # ---- reaper
    def r_GetResourcePath(s): return s.res
    def r_RecursiveCreateDirectory(s,p,i): os.makedirs(p,exist_ok=True); return 1
    def r_GetExtState(s,a,k): return s.ext.get(k,'')
    def r_SetExtState(s,a,k,v,p): s.ext[k]=v
    def r_DeleteExtState(s,a,k,p): s.ext.pop(k,None)
    def r_file_exists(s,p): return os.path.isfile(p)
    def r_EnumInstalledFX(s,i): return (True,)+s.fx[i] if i<len(s.fx) else (False,'','')
    def r_set_action_options(s,f): s.log.append(('opt',f))
    def r_atexit(s,f): s.atexit=f
    def r_defer(s,f): s.deferred=f
    def r_time_precise(s): return s.now
    def r_GetMousePosition(s): return s.mpos
    def r_TrackCtl_SetToolTip(s,t,x,y,top): s.tooltip=t
    def r_my_getViewport(s,*a): return (0,s.vp[1],s.vp[0],0)
    def r_CountSelectedTracks2(s,p,m): return sum(t['sel'] for t in s.tracks)
    def r_GetSelectedTrack2(s,p,i,m): return [t for t in s.tracks if t['sel']][i]
    master={'name':'MASTER','sel':False,'fx':[]}
    def r_GetMasterTrack(s,p): return s.master
    def r_GetMediaTrackInfo_Value(s,t,k): return float(s.tracks.index(t)+1) if k not in ('I_RECINPUT','I_RECARM','I_RECMON','B_AUTO_RECARM') else float(t.get(k,0))
    def r_IsTrackSelected(s,t): return bool(t['sel'])
    def r_SetMediaTrackInfo_Value(s,t,k,v):
        assert k in ('I_RECINPUT','I_RECARM','I_RECMON','B_AUTO_RECARM')
        if k=='I_RECARM' and v and t.get('B_AUTO_RECARM'): t['B_AUTO_RECARM']=t['I_RECARM']=0; return True      # what REAPER 7.86 does
        t[k]=v; return True
    def r_GetTrackName(s,t): return True, t['name'] or 'Track %d'%(s.tracks.index(t)+1)
    def r_GetProjectStateChangeCount(s,p): return len(s.log)
    def r_Undo_BeginBlock2(s,p): s.undo=getattr(s,'undo',0)+1
    def r_Undo_EndBlock2(s,p,d,f): s.undo-=1; s.log.append(('undo',d))
    def r_PreventUIRefresh(s,i): s.pui=getattr(s,'pui',0)+i
    def r_TrackList_AdjustWindows(s,b): pass
    def r_CountTracks(s,p): return len(s.tracks)
    def r_InsertTrackAtIndex(s,i,b): s.tracks.insert(i,dict({'name':'','sel':False,'fx':[]},**getattr(s,'trackdef',{})))
    def r_GetTrack(s,p,i): return s.tracks[i]
    def r_GetSetMediaTrackInfo_String(s,t,k,v,b): t['name']=v; return True,v
    def r_SetOnlyTrackSelected(s,t):
        for q in s.tracks:
            q['sel']=q is t
            if q.get('B_AUTO_RECARM'): q['I_RECARM']=int(q['sel'])
    def r_TrackFX_GetInstrument(s,t): return next((i for i,f in enumerate(t['fx']) if f.startswith('VST3i')),-1)
    def r_TrackFX_AddByName(s,t,n,rec,inst):
        assert isinstance(inst,int)
        s.tried.append(n)
        if n in s.fuzzy: n=s.fuzzy[n]
        elif n in s.fails or not any(n==f[0] for f in s.fx): return -1
        i=-1000-inst if inst<=-1000 else len(t['fx']); t['fx'].insert(i,n); s.log.append(('add',n,t['name'],i,rec)); return i
    tried=[]; fuzzy={}                                                                         # other names REAPER takes, and what it adds for them
    def r_TrackFX_GetNamedConfigParm(s,t,i,k): assert k=='fx_ident'; n=t['fx'][i&0xffffff]; return True,next(f[1] for f in s.fx if f[0]==n)+('<1234' if n.startswith('VST:') else '')
    def r_TrackFX_Show(s,t,i,f): s.log.append(('show',t['fx'][i&0xffffff],f)); s.floating[id(t),i]=f==3
    def r_TrackFX_GetFloatingWindow(s,t,i): return 'hwnd' if s.floating.get((id(t),i)) and not s.failwin else None
    def r_TrackFX_Delete(s,t,i): t['fx'].pop(i); return True
    def r_TrackFX_GetCount(s,t): return len(t['fx'])
    def r_TrackFX_GetFXGUID(s,t,i): return '{%s}'%t['fx'][i]
    def r_TrackFX_GetNumParams(s,t,i): return 6
    def r_TrackFX_GetParamName(s,t,i,j,b): return True,['Threshold','Ratio','Attack','Release','Mix','Out'][j]
    def r_ValidatePtr2(s,p,x,t): return any(x is q for q in s.tracks) or x is s.master or x=='take'
    def r_CountMediaItems(s,p): return 1
    def r_GetMediaItem(s,p,i): return 'item'
    def r_CountTakes(s,i): return 1
    def r_GetTake(s,i,k): return 'take'
    def r_GetTakeName(s,t): return 'x'
    def r_TakeFX_GetChainVisible(s,t): return 0
    def r_TakeFX_AddByName(s,t,n,i): s.log.append(('takeadd',n)); return 0
    def r_TakeFX_Show(s,t,i,f): s.log.append(('takeshow',i,f))
    def r_ValidatePtr(s,x,t): return x in s.projects
    def r_ExecProcess(s,c,t): s.exec.append(c); s.onexec(c) if hasattr(s,'onexec') else None; return '0\n'
    def r_PluginPicker_Exists(s,p): s.asked=getattr(s,'asked',0)+1; return os.path.exists(p)
    def r_PluginPicker_ReloadCategories(s): s.reloads=getattr(s,'reloads',0)+1; return s.canreload
    canreload=True
    def r_AddRemoveReaScript(s,a,sec,p,c): assert os.path.isfile(p),p; s.cmds.append(p); return 60000+len(s.cmds)
    def r_GetTrackFromPoint(s,x,y): return s.trackat,0
    def r_GetUserInputs(s,*a): s.preset=a[3]; return True,s.inp
    def r_EnumProjects(s,i): return s.projects[s.cur]
    def r_SelectProjectInstance(s,p): s.cur=s.projects.index(p); s.tracks=s.ptracks[p]
    def r_Main_SaveProjectEx(s,p,f,o): open(f,'w').write('x'); s.log.append(('save',p,f))
    def r_Main_OnCommand(s,c,f):
        s.log.append(('cmd',c))
        if c==41929:
            n='P%d'%(len(s.log)); s.projects.append(n); s.ptracks[n]=[]; s.r_SelectProjectInstance(n)
        if c==40860: s.projects.pop(s.cur); s.r_SelectProjectInstance(s.projects[0])
    def r_DeleteTrack(s,t): s.tracks[:]=[q for q in s.tracks if q is not t]
    system='macOS-arm64'
    def r_GetOS(s): return s.system
    def r_ShowConsoleMsg(s,t): s.log.append(('console',t))
    def r_PluginPicker_Capture(s,h,b,q): s.captured=h; s.shoot(b,q); return 'ok 600 400'
    picked=None; bridged=None                                                                  # the file the user picks; (from which look on, title or None) of a bridged window
    def r_GetUserFileNameForRead(s,*a): return (True,s.picked) if s.picked else (False,'')
    def r_PluginPicker_SetPicture(s,f,b,q):
        if not os.path.exists(f): return 'fail'
        shutil.copy(f,b); shutil.copy(f,q); return 'ok 800 400'
    def r_PluginPicker_CaptureBridged(s,n,a,b,q):
        s.looks=getattr(s,'looks',0)+1
        if not s.bridged or s.looks<s.bridged[0] or not (s.bridged[1]==n or a and not s.bridged[1]): return 'nowindow'
        if not b: return 'found'
        s.shoot(b,q); return 'ok 500 300'
    def r_GetPlayState(s): return 0
    # ---- the overlay of the extension: remembers what it was given, hands out queued events
    def r_PluginPicker_ViewOpen(s,f): s.view=read_view(f); s.open=True; return True
    def r_PluginPicker_ViewRefresh(s,f): s.view=read_view(f)
    def r_PluginPicker_ViewPreload(s,f): s.preloaded=read_view(f)
    def r_PluginPicker_ViewClose(s,a): s.open=False
    def r_PluginPicker_ViewEvent(s): return s.events.pop(0) if s.events else ''
    def r_PluginPicker_ViewSay(s,t): s.said=t
    faces={'Carlito':1.22,'DejaVu Serif':1.17,'Fira Sans':1.2,'FreeSans':1.1,'Lato':1.2,'Zed Mono':1.3}       # the fonts of this system and their line heights
    def r_PluginPicker_Fonts(s,n):
        if not n: return '\n'.join(sorted(s.faces))
        return '%.3f\t%s\t%s'%(s.faces[n],n,n+' Bold') if n in s.faces else ''
    def r_PluginPicker_ViewTarget(s,t): s.target=t
    def r_PluginPicker_ViewDragLabel(s,t): s.label=t
    def r_MB(s,t,h,k): s.box=t; return 1
    def r_ShowMessageBox(s,t,h,k): s.box=t; return s.answer
    answer=6
    def r_EnumerateFiles(s,d,i): l=sorted(f for f in os.listdir(d) if os.path.isfile(d+'/'+f)); return l[i] if 0<=i<len(l) else None
    # ---- gfx
    def g_init(s,title,w=0,h=0,dock=0,x=0,y=0):
        k=s.scale if s.system.startswith(('mac','OSX')) else 1; s.win=(title,w,h,x,y);     # elsewhere a window is counted in pixels
        s.G.w=int(w*k); s.G.h=int(h*k); s.G.ext_retina=float(s.scale)
        s.surf=cairo.ImageSurface(cairo.FORMAT_RGB24,int(w*k),int(h*k)); s.cr=cairo.Context(s.surf); return 1
    def g_quit(s): s.win=None; s.closed=True
    def g_update(s): pass
    def g_getchar(s,c=0):
        if c==65537: return 1|(2 if s.focus else 0)|4,0
        if not s.win: return -1,0
        if s.keys:
            k=s.keys.pop(0); return k if isinstance(k,tuple) else (k,0)
        return 0,0
    def g_set(s,r,g=None,b=None,a=1,mode=0,*x): s.c=(r,g,b,a)
    @property
    def cr(s):
        d=int(s.G.dest) if s.G.dest is not None else -1
        if d>=0:
            if d not in s.icr: s.icr[d]=cairo.Context(s.imgs[d])
            c=s.icr[d]
            s.face(c,*s.fonts.get(s.font,(12,0))); return c
        return s._cr
    @cr.setter
    def cr(s,v): s._cr=v; s.icr={}
    def g_setimgdim(s,i,w,h): s.imgs[i]=cairo.ImageSurface(cairo.FORMAT_RGB24,int(w),int(h)); s.icr.pop(i,None)
    def src(s): s.cr.set_source_rgba(*[max(0,min(1,v)) for v in s.c])
    def g_rect(s,x,y,w,h,f=1): s.src(); s.cr.rectangle(int(x),int(y),int(w),int(h)); s.cr.fill()
    def g_gradrect(s,x,y,w,h,r,g,b,a,*d):
        p=cairo.LinearGradient(0,y,0,y+h); p.add_color_stop_rgb(0,r,g,b); p.add_color_stop_rgb(1,*[max(0,c+e*h) for c,e in zip((r,g,b),d[4:7])])
        s.cr.set_source(p); s.cr.rectangle(int(x),int(y),int(w),int(h)); s.cr.fill()
    def g_circle(s,x,y,r,f=0,aa=1):
        s.src(); s.cr.new_path(); s.cr.arc(x+.5,y+.5,r+.5,0,6.2832); s.cr.fill() if f else (s.cr.set_line_width(1),s.cr.stroke())
    def g_line(s,a,b,c,d,aa=1): s.src(); s.cr.set_line_width(1); s.cr.move_to(a+.5,b+.5); s.cr.line_to(c+.5,d+.5); s.cr.stroke()
    def g_setfont(s,i,n=None,sz=0,fl=0):
        if n: s.fonts[i]=(sz,fl,n)
        s.font=i
        if s.cr is None: s.surf=cairo.ImageSurface(cairo.FORMAT_RGB24,9,9); s.cr=cairo.Context(s.surf)
        s.face(s.cr,*s.fonts[i])
    def face(s,c,sz,fl,n=None):                                                                        # gfx is given the height of a line, not of the letters
        f,k=('Liberation Sans',1.17) if s.system.startswith(('mac','OSX')) else ('Open Sans',1.36) if s.system.startswith('Win') else ('Inter',1.21)
        base=(n or '').replace(' Bold','')
        if base in s.faces: f,k,fl=base,s.faces[base],fl or base!=n
        c.select_font_face(f,0,1 if fl else 0); c.set_font_size(sz/k)
    def g_measurestr(s,t):
        e=s.cr.text_extents(t); return int(e[4]),int(s.fonts[s.font][0])
    def g_drawstr(s,t,fl=0,r=0,b=0):
        x,y=s.G.x,s.G.y; w,h=s.g_measurestr(t); s.words.setdefault(int(s.G.dest),[]).append((t,(x+r)/2 if fl&1 else r-w/2 if fl&2 else x+w/2,(y+b)/2)); s.cr.save(); s.cr.rectangle(x,y,r-x,b-y); s.cr.clip()
        if fl&1: x+=(r-x-w)/2
        if fl&2: x=r-w
        if fl&4: y+=(b-y-h)/2
        s.src(); s.cr.move_to(x,y+h*.8); s.cr.show_text(t); s.cr.restore()
    def g_loadimg(s,i,p):
        try:
            if p.endswith('.jpg'):
                from PIL import Image; Image.open(p).save('/tmp/_x.png'); p='/tmp/_x.png'
            s.imgs[i]=cairo.ImageSurface.create_from_png(p); return i
        except Exception: return -1
    def g_getimgdim(s,i):
        m=s.imgs.get(i); return (m.get_width(),m.get_height()) if m else (0,0)
    def g_blit(s,i,sc,rot,sx,sy,sw,sh,dx,dy,dw,dh):
        if i>=10: s.words.setdefault(int(s.G.dest),[]).extend((t,x-sx+dx,y-sy+dy) for t,x,y in s.words.get(i,[]) if 0<=y-sy<dh)
        c=s.cr; c.save(); c.rectangle(dx,dy,dw,dh); c.clip(); c.translate(dx,dy); c.scale(dw/sw,dh/sh); c.set_source_surface(s.imgs[i],-sx,-sy); c.paint_with_alpha(s.c[3]); c.restore()
    def g_setcursor(s,c): s.cursor=c
    def g_showmenu(s,t): s.lastmenu=t; m=s.menu; return m(t) if callable(m) else m
    def pick(s,name):                                                                          # answers the next menu with the entry of that name
        def f(t):
            n=0
            for e in t.split('|'):
                sub='>' in e[:2]; e=e.lstrip('<!') if not e.startswith('#') else '#'
                if sub or not e: continue
                n+=1
                if e==name: return n
            raise AssertionError((name,t))
        s.menu=f
    # ---- input
    def move(s,x,y): s.G.mouse_x=x*s.scale; s.G.mouse_y=y*s.scale
    words={}
    def at(s,text,nth=0,cat=False):                                                                       # where a text is in the window, in points
        l=[(x/s.scale,y/s.scale) for t,x,y in s.words.get(-1,[]) if t==text and (not cat or x<230*s.scale and y>60*s.scale)]; assert len(l)>nth,(text,[w[0] for w in s.words.get(-1,[])]); return l[nth]
    def sees(s,text): return any(t==text for t,x,y in s.words.get(-1,[]))
    def hit(s,text,nth=0,cat=False,**k): s.step(2); p=s.at(text,nth,cat); s.click(*p,**k); s.step(1)
    def drag(s,a,b,shot=None):
        s.step(20); p,q=s.at(a),s.at(b,cat=True) if isinstance(b,str) else b; s.move(*p); s.step(); s.G.mouse_cap=1; s.step(); s.move((p[0]+q[0])/2,(p[1]+q[1])/2); s.step(2); s.move(*q); s.step(2)
        if shot: s.shot(shot)
        s.G.mouse_cap=0; s.step(2)
    def click(s,x,y,mod=0,btn=1):
        s.move(x,y); s.step(); s.G.mouse_cap=btn|mod; s.step(); s.G.mouse_cap=mod; s.step(); s.G.mouse_cap=0
    def type(s,t): s.keys+= [ord(c) if ord(c)<128 else (0x75000000|ord(c)) for c in t]; s.step(2)
    def shot(s,f): s.surf.write_to_png(f)
def install(res='/tmp/rp'):
    shutil.rmtree(res,ignore_errors=True); os.makedirs(res+'/Scripts'); shutil.copytree(os.path.dirname(HERE)+'/Extensions/PluginPicker',res+'/Scripts/PluginPicker')
    shutil.copy(U+'reaper-fxtags.ini',res+'/reaper-fxtags.ini')
