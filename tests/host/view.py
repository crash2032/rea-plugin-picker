"""Writes view.tsv for the host from a folder of <uid>.png / <uid>_s.png pictures. Arguments: folder, path prefix used in the file, output."""
import os,sys,random
d,pre,out=sys.argv[1:4]; random.seed(3)
FX="EQ|Analog EQ|Compressor|Multiband|Limiter|Clipper|Transient Shaper|Gate|De-Esser|Channel Strip|Preamp|Saturation|Tape|Lo-Fi|Distortion|Amp Sim|Enhancer|Spectral|Mastering|Vocal|Pitch|Delay|Reverb|Modulation|Filter|Stereo|Utility".split('|')
L=["O\tthumb\t120","O\tcrop\t54","O\tdim\t72","O\tnames\t0","O\tblur\t0","O\thome\t"+os.environ.get("PP_HOME","all"),"O\tnoall\t"+os.environ.get("PP_NOALL","0"),"O\tfont\t"+os.environ.get("PP_FONT",""),"O\tmissing\t1","O\tdirs\tReverb|Delay|Vocal","O\tdircolor\t"+os.environ.get("PP_COLOR","82b4ff"),"O\ttarget\tAdd to: 1 · Vocal","O\tswitch\tShow Folders","C\tinst\tInstruments","C\tfx\t"+"|".join(FX),"C\tallinst\tInstruments","C\tallfx\t"+"|".join(FX)]
import struct
P=[]
for f in sorted(os.listdir(d)):
    if f.endswith('_s.png') or not f.endswith('.png'): continue
    u=f[:-4]; n,_,v=u.partition('__'); w,h=struct.unpack('>II',open(d+'/'+f,'rb').read(24)[16:24]); inst=n in('massive','massive_x','kontakt_8','serum','diva','battery_4','opal') or random.random()<.06
    c='Instruments' if inst else random.choice(FX); P.append((0 if inst else 1+FX.index(c),[u,n.replace('_',' ').title(),v.replace('_',' ').title(),c,int(inst),1,w,h,1,0,0,0,0,pre+u+'_s.png',pre+u+'.png','']))
if os.environ.get('PP_BENCH'):                              # as on a new computer: most plugins have no picture yet
    P+=[(random.randrange(20),['bare%d__x'%i,random.choice(['Tape Machine %d','Neutron %d Transient Shaper','Quad Limiter %d','Precision Comp-Limiter %d'])%i,'Maker',random.choice(FX),0,0,0,0,0,0,0,0,0,'none','none','']) for i in range(140)]
P.append((99,['none__x','Plugin Without Preview','Nobody','Utility',0,0,0,0,0,1,0,0,5,'none','none','']))
L+=["P\t"+"\t".join(map(str,p)) for _,p in sorted(P,key=lambda x:(x[0],x[1][1]))]
open(out,'w',encoding='utf-8').write("\n".join(L)+"\n"); print(len(P),'plugins')
