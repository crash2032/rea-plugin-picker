from sim import *
import random
def fakeimg(uid,small,big):
    random.seed(uid); w,h=1000,random.choice([520,640,760]); f=cairo.ImageSurface(cairo.FORMAT_RGB24,w,h); c=cairo.Context(f)
    c.set_source_rgb(.8,.8,.8); c.paint(); base=[random.random()*.5+.1 for _ in range(3)]
    c.set_source_rgb(*base); c.rectangle(0,90,w,h-90); c.fill()
    for i in range(random.randint(4,9)):
        c.set_source_rgb(*[min(1,b+.35) for b in base]); c.arc(110+i*100,h*.6,38,0,6.3); c.fill(); c.set_source_rgb(1,1,1); c.set_line_width(5); c.move_to(110+i*100,h*.6); c.line_to(110+i*100+22,h*.6-26); c.stroke()
    f.write_to_png(big); g=cairo.ImageSurface(cairo.FORMAT_RGB24,380,int(h*.38)); d=cairo.Context(g); d.scale(.38,.38); d.set_source_surface(f); d.paint(); g.write_to_png(small)
def wire(s,status='ok'):
    def ex(c):
        if 'capture.sh' in c:
            j=open(s.res+'/Data/PluginPicker/job.txt').read().split('\n')
            if j[4]:                                              # a bridged plugin: "look", then "take"
                s.modes=getattr(s,'modes',[])+[j[4]]
                if not s.bridged or len(s.modes)<s.bridged[0]: open(j[3],'w').write('nowindow\n'); return
                if j[4]=='look': open(j[3],'w').write('found\n'); return
            if status=='ok': fakeimg(j[0],j[2],j[1])
            open(j[3],'w').write(status+(' 600 400' if status=='ok' else ' 0 0 0')+'\n')
    s.onexec=ex; s.shoot=lambda b,q: fakeimg(b,q,b)
D='/tmp/rp/Data/PluginPicker/'
def adds(s): return [l for l in s.log if l[0]=='add']
