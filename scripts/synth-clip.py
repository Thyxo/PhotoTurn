# syntetisk klip: hånd vender et kort (bagside -> forside), med sløring, støj, lys. synth.py ud kort seed [vend_sek] [tommel]
import cv2,numpy as np,sys,json,glob,os,subprocess
out,card,seed=sys.argv[1],sys.argv[2],int(sys.argv[3]); dur=float(sys.argv[4]) if len(sys.argv)>4 else .55
rng=np.random.default_rng(seed); R=os.path.join(os.path.dirname(os.path.abspath(__file__)),'../ios/PhotoTurn/Resources/'); C=R+'Cards/'
W,H,N=1080,1440,84
pool=sorted(glob.glob(R+'Pool/*.jpg'))
bg=cv2.imread(pool[seed*37%len(pool)]); s=max(W/bg.shape[1],H/bg.shape[0]); bg=cv2.resize(bg,None,fx=s*1.05,fy=s*1.05,interpolation=cv2.INTER_CUBIC)[:H,:W]
bg=cv2.GaussianBlur(bg,(0,0),2.5).astype(np.float32)/255*.8
def art(n):
    a=cv2.imread(C+n+'.png',-1).astype(np.float32)/255
    a=cv2.resize(a,(500,698),interpolation=cv2.INTER_AREA); return a
F,B=art(card),art('back-red'); B=B[:,::-1]
hh,ww=698,500
# afrundede hjørner
m=np.zeros((hh,ww),np.float32); r=26; cv2.rectangle(m,(r,0),(ww-r,hh),1,-1); cv2.rectangle(m,(0,r),(ww,hh-r),1,-1)
for x,y in((r,r),(ww-r,r),(r,hh-r),(ww-r,hh-r)): cv2.circle(m,(x,y),r,1,-1)
def flat(a): 
    al=a[...,3:4]; return a[...,:3]*al+(1-al)*.98
F,B=flat(F),flat(B)
for A in (F,B):
    A[:12]=.98;A[-12:]=.98;A[:,:12]=.98;A[:,-12:]=.98
tilt=rng.uniform(-.12,.12); yaw1=rng.uniform(-.2,.2); pitch=rng.uniform(-.15,.15); f=1500.; Z=1500.; size=rng.uniform(430,560)
t0=1.35; ph=rng.uniform(0,6,8)
def pose(t):
    u=np.clip((t-t0)/dur,0,1); e=u*u*(3-2*u); th=np.pi*(1-e)+yaw1*e
    wob=lambda k:2.5*np.sin(2*np.pi*(.9+.35*k)*t+ph[k])
    cx=W/2+rng0[0]+wob(0)+60*np.sin(np.pi*e); cy=H*.52+wob(1)-25*np.sin(np.pi*e)
    return th+.01*wob(2),tilt+.004*wob(3)+.1*np.sin(np.pi*e),pitch,cx,cy
rng0=rng.uniform(-60,60,2)
def quad(t):
    th,ti,pi_,cx,cy=pose(t); h=size/2; w=h*.716
    P=np.array([[-w,-h,0],[w,-h,0],[w,h,0],[-w,h,0]],float)
    Ry=np.array([[np.cos(th),0,np.sin(th)],[0,1,0],[-np.sin(th),0,np.cos(th)]]);Rx=np.array([[1,0,0],[0,np.cos(pi_),-np.sin(pi_)],[0,np.sin(pi_),np.cos(pi_)]]);Rz=np.array([[np.cos(ti),-np.sin(ti),0],[np.sin(ti),np.cos(ti),0],[0,0,1]])
    P=P@(Rz@Rx@Ry).T; z=Z+P[:,2]
    return np.stack([cx+f*P[:,0]/z,cy+f*P[:,1]/z],1),np.cos(th),np.sin(th)
src=np.array([[0,0],[ww,0],[ww,hh],[0,hh]],np.float32)
yy,xx=np.mgrid[0:hh,0:ww].astype(np.float32)
def draw(t):
    q,c,s=quad(t); face=c>0
    I=(F if face else B)
    sh=(.62+.25*abs(c)+.10*s)*(1-.12*(xx/ww if face else 1-xx/ww))*(1-.10*yy/hh); col=np.array([.90,.97,1.0],np.float32)
    I=I*sh[...,None]*col
    M=cv2.getPerspectiveTransform(src-.0,q.astype(np.float32)); 
    a=cv2.warpPerspective(m,M,(W,H),flags=cv2.INTER_LINEAR); im=cv2.warpPerspective(I.astype(np.float32),M,(W,H),flags=cv2.INTER_AREA,borderMode=cv2.BORDER_REPLICATE)
    o=bg*(1-a[...,None])+im*a[...,None]
    # hånd: fingre bag kortet + tommel over nederste venstre langside
    base=(q[2]+q[3])/2; hand=np.zeros((H,W),np.float32)
    cv2.ellipse(hand,(int(base[0]),int(base[1]+170)),(120,170),0,0,360,1,-1); hand=hand*(1-a)
    if face or True:
        e0=q[3]*.72+q[0]*.28 if face else q[2]*.72+q[1]*.28; inn=(q[2]-q[3]) if face else (q[3]-q[2]); n=np.linalg.norm(inn)+1e-6
        tip=e0+inn*.16; p0=base+np.array([0,150]); thumb=np.zeros((H,W),np.float32)
        cv2.line(thumb,tuple(int(v*16) for v in p0),tuple(int(v*16) for v in e0),1,52,cv2.LINE_AA,4); cv2.line(thumb,tuple(int(v*16) for v in e0),tuple(int(v*16) for v in tip),1,46,cv2.LINE_AA,4)
        hand=np.maximum(hand,thumb)
    hs=cv2.GaussianBlur(hand,(0,0),18)
    skin=np.array([.42,.55,.78],np.float32)*(.75+.25*hs[...,None])
    return o*(1-hand[...,None])+skin*hand[...,None]
os.makedirs(out,exist_ok=True); gt=[]
p=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','bgr24','-s',f'{W}x{H}','-r','30','-i','-','-c:v','libx264','-preset','veryfast','-b:v','14M','-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-vf','scale=out_color_matrix=bt709',out+'/clip.mp4'],stdin=subprocess.PIPE)
K=6
for i in range(N):
    t=i/30; mv=np.abs(quad(t)[0]-quad(t+.016)[0]).max(); k=1 if mv<.7 else K
    a=sum((draw(t+(j/k-.5)*.016)**2.2) for j in range(k))/k
    a=np.clip(a,0,1)**(1/2.2); a=cv2.GaussianBlur(a,(0,0),.8)
    a+=rng.normal(0,.012,(H,W,1)).astype(np.float32)+cv2.resize(rng.normal(0,.008,(H//2,W//2,3)).astype(np.float32),(W,H))
    p.stdin.write((np.clip(a,0,1)*255).astype(np.uint8).tobytes())
    q,c,s=quad(t); gt.append(dict(q=q.tolist(),c=float(c)))
p.stdin.close();p.wait(); json.dump(gt,open(out+'/gt.json','w'))
