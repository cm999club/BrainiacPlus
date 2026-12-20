import numpy as np
from PIL import Image, ImageFilter
W,H=1920,1080
rng=np.random.default_rng(7)
from PIL import Image as _I
def noise(seed):
    r=np.random.default_rng(seed);acc=np.zeros((H,W))
    for k,amp in((8,1),(16,.5),(32,.25),(64,.12)):
        n=r.random((k*9//16+1,k));acc+=amp*np.asarray(_I.fromarray((n*255).astype('uint8')).resize((W,H),_I.BICUBIC))/255
    acc=(acc-acc.min())/(acc.max()-acc.min());return acc**1.8
NZ=None
def blob(img,cx,cy,r,col,a):
    global NZ
    if NZ is None: NZ=noise(11)
    y,x=np.ogrid[:H,:W]
    d=np.exp(-(((x-cx)**2+(y-cy)**2)/(2*r*r)))*(0.25+1.2*NZ)
    for i in range(3): img[...,i]+=d*col[i]*a
def stars(img,n,seed):
    r=np.random.default_rng(seed)
    xs=r.integers(0,W,n); ys=r.integers(0,H,n); b=r.random(n)**3
    for x,y,v in zip(xs,ys,b):
        img[y,x]+=255*(0.3+0.7*v)
        if v>0.7:
            for dx,dy in((1,0),(-1,0),(0,1),(0,-1)):
                if 0<=y+dy<H and 0<=x+dx<W: img[y+dy,x+dx]+=120*v
def make(name,blobs,nstars,seed,dark=1.0):
    img=np.zeros((H,W,3)); img[...]= [11,7,23]
    for b in blobs: blob(img,*b)
    neb=Image.fromarray(np.clip(img,0,255).astype('uint8')).filter(ImageFilter.GaussianBlur(30))
    img=np.asarray(neb).astype(float)*dark
    stars(img,nstars,seed)
    Image.fromarray(np.clip(img,0,255).astype('uint8')).save(name,quality=92)
P=(125,68,241);O=(255,122,26);M=(224,64,251);C=(60,200,255)
make('bg_content.jpg',[(1700,120,420,P,0.55),(150,1000,380,M,0.35),(1500,1050,300,O,0.18)],900,1,0.9)
make('bg_content2.jpg',[(200,100,420,P,0.5),(1800,950,400,M,0.32),(900,1100,300,C,0.12)],900,2,0.9)
make('bg_divider.jpg',[(960,540,560,P,0.55),(1350,380,360,M,0.35),(560,760,330,O,0.3),(1600,900,250,C,0.15)],1600,3)
make('bg_cover.jpg',[(1400,500,560,P,0.6),(1700,280,330,M,0.38),(1150,850,320,O,0.32),(300,150,250,C,0.12)],1800,4)
# liquid glass orb
s=600;y,x=np.ogrid[:s,:s];c=s/2;r=np.sqrt((x-c)**2+(y-c)**2)/c
a=np.clip(1-r,0,1)**0.6*255*(r<1)
rgb=np.zeros((s,s,3));rgb[...]=[200,170,255]
hl=np.exp(-(((x-s*0.35)**2+(y-s*0.3)**2)/(2*(s*0.12)**2)))
rgb+=hl[...,None]*80
rim=np.exp(-((r-0.93)**2)/(2*0.03**2))
alpha=np.clip(a*0.18+rim*170+hl*120,0,255)*(r<1)
Image.fromarray(np.dstack([np.clip(rgb,0,255),alpha]).astype('uint8'),'RGBA').save('orb.png')
