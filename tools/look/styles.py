# Одна комната в десяти стилях (карточки «Дизайн по фото», «Сделать дизайн», «Идеи»): снимок carousel-design-after, отделка — по перспективе. Запуск из tools/look: python3 styles.py; в приложение — 960 px, JPEG 80, DemoRenders/style-<номер>.jpg
import cv2, numpy as np, sys
rng=np.random.default_rng(5)
src=cv2.imread('../../Markaryan/DemoRenders/carousel-design-after.jpg').astype(np.float32)/255
H,W=src.shape[:2]; SS=1
def lin(c): return np.where(c<=.04045,c/12.92,((c+.055)/1.055)**2.4)
def srgb(c): c=np.clip(c,0,1); return np.where(c<=.0031308,c*12.92,1.055*c**(1/2.4)-.055)
def hexc(h): h=h.lstrip('#'); return np.array([int(h[i:i+2],16) for i in (4,2,0)],np.float32)/255
L=lin(src).astype(np.float32); lum=(L@np.array([.0722,.7152,.2126],np.float32))
def poly(*pts,soft=1.2):
    m=np.zeros((H*4,W*4),np.uint8)
    for p in pts: cv2.fillPoly(m,[np.round(np.array(p,np.float32)*4).astype(np.int32)],255,cv2.LINE_AA)
    m=cv2.resize(m,(W,H),interpolation=cv2.INTER_AREA).astype(np.float32)/255
    return cv2.GaussianBlur(m,(0,0),soft) if soft else m
hsv=cv2.cvtColor(src,cv2.COLOR_BGR2HSV)
# предметы
sofa=poly([(315,1073),(315,918),(322,905),(400,868),(402,832),(412,815),(440,806),(468,786),(492,782),(500,800),(505,815),(640,812),(760,814),(795,818),(803,826),(812,816),(900,811),(1050,811),(1102,812),(1108,790),(1125,782),(1142,786),(1165,802),(1190,815),(1205,832),(1207,868),(1285,905),(1292,918),(1292,1073)])
rug=poly([(507,776),(690,776),(700,820),(505,815),(498,790)],[(908,776),(1096,777),(1108,790),(1102,812),(895,818)],[(740,800),(850,800),(850,818),(740,818)],[(249,994),(312,938),(316,998)],[(1292,960),(1330,997),(1292,997)])
_e=[(799+115.5*np.cos(t),764+33*np.sin(t)) for t in np.linspace(0,2*np.pi,72)]
table=np.maximum(poly(_e),poly([(704,775),(893,775),(893,819),(849,819),(849,790),(748,790),(748,819),(704,819)]))
curt=poly([(440,254),(598,255),(599,330),(607,738),(560,738),(520,733),(485,741),(442,735)],[(1000,255),(1163,254),(1163,735),(1085,730),(1040,738),(991,737),(996,600),(1000,330)])
pot=poly([(1081,692),(1118,686),(1157,692),(1158,715),(1148,755),(1148,768),(1118,772),(1090,768),(1088,755),(1080,715)])
gx=np.zeros((H,W),np.float32); gx[430:705,1025:1215]=1
green=((hsv[...,0]>50)&(hsv[...,0]<150)&(hsv[...,1]>.18)|(lum<.045))&(gx>0)
stem=poly([(1112,600),(1122,600),(1122,692),(1112,692)])
plant=np.maximum(cv2.GaussianBlur(cv2.morphologyEx(green.astype(np.uint8),cv2.MORPH_CLOSE,np.ones((3,3),np.uint8)).astype(np.float32),(0,0),1),stem)
lamp=poly([(784,106),(816,106),(816,128),(803,131),(803,348),(806,400),(853,411),(850,417),(800,420),(750,416),(752,410),(797,400),(797,348),(799,131),(784,128)])
obj=np.clip(np.maximum.reduce([sofa,rug,table,curt,pot,plant,lamp]),0,1)
# плоскости
lw=poly([(-40,-85),(441,250),(441,738),(-40,1048)]); rw=poly([(1640,-85),(1162,250),(1162,735),(1640,1045)])
bl=poly([(-40,1021),(441,722),(441,738),(-40,1048)],soft=.8); br=poly([(1640,1016),(1162,719),(1162,735),(1640,1045)],soft=.8)
bw=poly([(598,262),(1000,262),(1000,328),(985,328),(612,328),(605,340),(598,340)])*0+poly([(440,262),(1163,262),(1163,318),(440,318)])
base=np.maximum(bl,br)
wallL=lw*(1-base); wallR=rw*(1-base)
floor=poly([(441,738),(607,706),(990,706),(1162,735),(1640,1046),(1640,1090),(-40,1090),(-40,1047)])
ceil=poly([(-40,-90),(1640,-90),(1162,250),(441,250)])
def free(m,keep=()):
    o=np.zeros((H,W),np.float32)
    for x in (sofa,rug,table,curt,pot,plant,lamp): o=np.maximum(o,x)
    return m*(1-o)
def shade(mask,sig,pw=1.0):
    m=(mask>.95).astype(np.float32); b=cv2.GaussianBlur(lum*m,(0,0),sig)/np.maximum(cv2.GaussianBlur(m,(0,0),sig),1e-3)
    ref=np.median(lum[mask>.95]); return np.clip(b/ref,.15,2.2)**pw
f=900.
def tex(img,m_per_px,quad,wm,hm):
    # img — плитка, quad — углы плоскости в кадре (0,0),(wm,0),(wm,hm),(0,hm)
    P=int(170); w,h=int(wm*P),int(hm*P); big=np.zeros((h,w,3),np.float32)
    s=m_per_px*P; t=cv2.resize(img,None,fx=s,fy=s,interpolation=cv2.INTER_AREA if s<1 else cv2.INTER_CUBIC)
    ny,nx=h//t.shape[0]+2,w//t.shape[1]+2; big=np.tile(t,(ny,nx,1))[:h,:w]
    M=cv2.getPerspectiveTransform(np.float32([(0,0),(w,0),(w,h),(0,h)]),np.float32(quad))
    return cv2.warpPerspective(big,M,(W,H),flags=cv2.INTER_AREA)
QF=[(500,700),(1103,697),(1679,1073),(-79,1073)]
QL=[(-40,-85),(441,250),(441,738),(-40,1048)]; QR=[(1162,250),(1640,-85),(1640,1045),(1162,735)]
def sw(n):
    t=cv2.imread(f'../../Markaryan/FinishSwatches/texture-{n}.jpg'); return (cv2.imread(f'../../Markaryan/FinishSwatches/floor-{n}.jpg') if t is None else t).astype(np.float32)/255
def gray(t): g=t.mean(2,keepdims=True); return np.repeat(g/g.mean()*.8,3,2)
def noise(n,sig,a):
    z=rng.normal(size=(n,n)).astype(np.float32); p=int(sig*3)+2; z=cv2.GaussianBlur(np.pad(z,p,mode="wrap"),(0,0),sig)[p:-p,p:-p]; z/=z.std(); return z*a
def paint(h): return np.ones((64,64,3),np.float32)*hexc(h),1/170
def plaster(h,a=.014):
    n=512; z=noise(n,28,a)+noise(n,7,a*.5)+noise(n,1.4,a*.35); return np.clip(hexc(h)*(1+z[...,None]),0,1),1/170
def brick(h,mort='#b9aea2'):
    # 1 м × 1 м при 512 px: кирпич 25×6,5 см
    n=1024; img=np.ones((n,n,3),np.float32)*hexc(mort)*(1+noise(n,2,.05)[...,None]); rows=14; bh=n/rows; bw=n/4
    for r in range(rows):
        for c in range(-1,5):
            x=c*bw+(bw/2 if r%2 else 0); col=hexc(h)*(1+rng.normal()*.16)*np.array([1+rng.normal()*.05,1,1+rng.normal()*.03],np.float32)
            y0,y1=int(r*bh+6),int((r+1)*bh-4); x0,x1=int(x+5),int(x+bw-5)
            for dx in (0,):
                a,b=max(0,x0),min(n,x1)
                if b>a: img[y0:y1,a:b]=col; img[y1-3:y1,a:b]*=.72; img[y0:y0+2,a:b]*=1.14
    return np.clip(img*(1+(noise(n,1.2,.07)+noise(n,9,.05))[...,None]),0,1),1/1024
def slats(h,gap='#2a211b'):
    n=512; img=np.ones((n,n,3),np.float32)*hexc(gap)
    for i in range(10):
        x=int(i*n/10); c=hexc(h)*(1+rng.normal()*.07); g=np.linspace(1.08,.86,int(n/10*.68))[None,:,None]
        img[:,x:x+g.shape[1]]=c*g
    return np.clip(img*(1+cv2.GaussianBlur(rng.normal(size=(n,n)).astype(np.float32),(1,0),sigmaX=.8,sigmaY=30)[...,None]*.5),0,1),.6/512
def wallpic(quad,wm,hm,fn):
    P=300; w,h=int(wm*P),int(hm*P); img=np.zeros((h,w,3),np.float32); al=np.zeros((h,w),np.float32); fn(img,al,P)
    M=cv2.getPerspectiveTransform(np.float32([(0,0),(w,0),(w,h),(0,h)]),np.float32(quad))
    return cv2.warpPerspective(img,M,(W,H),flags=cv2.INTER_AREA),cv2.warpPerspective(al,M,(W,H),flags=cv2.INTER_AREA)
WL,HL=2.9,2.8
def frames(items):
    def fn(img,al,P):
        for x,y,w,h,fc,cols in items:
            X,Y,X1,Y1=[int(v*P) for v in (x,y,x+w,y+h)]
            img[Y:Y1,X:X1]=hexc(fc); al[Y:Y1,X:X1]=1; d=int(.02*P); img[Y+d:Y1-d,X+d:X1-d]=hexc(cols[0])
            cx,cy=(X+X1)//2,(Y+Y1)//2
            cv2.ellipse(img,(cx,cy-(Y1-Y)//9),((X1-X)//4,(Y1-Y)//5),0,0,360,[float(v) for v in hexc(cols[1])],-1,cv2.LINE_AA)
            cv2.rectangle(img,(X+(X1-X)//4,cy+(Y1-Y)//12),(X1-(X1-X)//5,Y1-(Y1-Y)//5),[float(v) for v in hexc(cols[2])],-1)
    return fn
def mould(h):
    def fn(img,al,P):
        def box(x,y,w,hh):
            X,Y,X1,Y1=[int(v*P) for v in (x,y,x+w,y+hh)]
            for d,k in ((0,.62),(3,1.18),(8,.8),(11,1.1)):
                cv2.rectangle(img,(X+d,Y+d),(X1-d,Y1-d),[float(v) for v in np.clip(hexc(h)*k,0,1)],3,cv2.LINE_AA); cv2.rectangle(al,(X+d,Y+d),(X1-d,Y1-d),.85,3,cv2.LINE_AA)
        for i in range(3): box(.12+i*.93,.25,.78,1.45); box(.12+i*.93,1.9,.78,.62)
    return fn
def arch(c1,c2):
    def fn(img,al,P):
        for x in (.45,1.6):
            X,X1=int(x*P),int((x+.8)*P); r=(X1-X)//2; top=int(.95*P)
            cv2.ellipse(img,(X+r,top),(r,r),0,180,360,[float(v) for v in hexc(c1)],-1,cv2.LINE_AA); cv2.ellipse(al,(X+r,top),(r,r),0,180,360,1.,-1,cv2.LINE_AA)
            img[top:int(2.35*P),X:X1]=hexc(c1); al[top:int(2.35*P),X:X1]=1
            img[top-r:int(2.35*P),X:X+int(.05*P)]=hexc(c2)
            for y in (1.35,1.85): img[int(y*P):int((y+.035)*P),X:X1]=hexc(c2)
    return fn
def deco(c,g):
    def fn(img,al,P):
        cx,cy=int(1.45*P),int(1.5*P)
        for k in range(6):
            r=int((.35+.16*k)*P); cv2.ellipse(img,(cx,cy),(r,r),0,180,360,[float(v) for v in hexc(g)],int(.018*P),cv2.LINE_AA); cv2.ellipse(al,(cx,cy),(r,r),0,180,360,1.,int(.018*P),cv2.LINE_AA)
        for x in (.12,.2,2.7,2.78):
            cv2.line(img,(int(x*P),int(.15*P)),(int(x*P),int(2.6*P)),[float(v) for v in hexc(g)],int(.018*P)); cv2.line(al,(int(x*P),int(.15*P)),(int(x*P),int(2.6*P)),1.,int(.018*P))
    return fn
def recolor(out,mask,h,ref=None,gain=1.,contrast=1.):
    ref=ref or np.median(lum[mask>.95]); k=(np.clip(lum/ref,.02,3)**contrast)[...,None]
    c=lin(hexc(h)).astype(np.float32)*k*gain; return out*(1-mask[...,None])+c*mask[...,None]
def render(s):
    out=L.copy()
    m=free(ceil); out=recolor(out,m,s.get('ceil','#e9e6e0'),contrast=.8)
    shL,shR,shF=shade(free(wallL),30,1),shade(free(wallR),14,1),shade(free(floor),26,.9)
    for quad,mask,sh,key in ((QL,free(wallL),shL,'left'),(QR,free(wallR),shR,'right')):
        t,mp=s.get(key) or s['wall']; a=lin(tex(t,mp,quad,WL,HL)); 
        d=s.get('deco') if key=='left' else s.get('decoR')
        if d is not None:
            i,al=wallpic(quad,WL,HL,d); a=a*(1-al[...,None])+lin(i)*al[...,None]
        a=a*(sh**.8*.93)[...,None]; out=out*(1-mask[...,None])+a*mask[...,None]
    bm=free(bw); bm=bm*(1-poly([(600,322),(1000,322),(1000,400),(600,400)]))
    out=recolor(out,bm,s.get('back',s['tone']))
    fl,mp=s['floor']; a=lin(tex(fl,mp,QF,4.0,3.9))*shF[...,None]; m=free(floor); out=out*(1-m[...,None])+a*m[...,None]
    if 'skirt' in s: out=recolor(out,free(base),s['skirt'])
    out=recolor(out,sofa,s['sofa'],gain=.93,contrast=s.get('sc',1)); out=recolor(out,curt*(1-plant),s['curtain'],gain=.9,contrast=s.get('cc',1.))
    out=recolor(out,rug,s['rug']); out=recolor(out,table,s['table']); out=recolor(out,pot*(1-plant),s.get('pot','#d9d2c6'))
    if 'lamp' in s: out=out*(1-lamp[...,None])+lin(hexc(s['lamp']))*lamp[...,None]
    if 'frame' in s:
        z=poly([(607,322),(990,322),(990,706),(607,706)]); fr=np.clip((.86-lum)/.12,0,1)*z*(1-lamp)*(1-table)
        out=out*(1-(fr*.9)[...,None])+lin(hexc(s['frame']))*(fr*.9)[...,None]
    t=np.array(s.get('light',(1,1,1)),np.float32); return srgb(out*t)
D=lambda n,s: (sw(n),s)
S={
 'modern':dict(wall=paint('#e9e4dc'),left=slats('#b08a62'),tone='#e6e0d6',floor=D('oak',2.4/1024),sofa='#5b5e61',curtain='#c9c1b5',rug='#d8d2c7',table='#3a3532',lamp='#c79a4a',skirt='#efece6'),
 'scandi':dict(wall=paint('#f6f5f2'),tone='#f4f2ee',floor=(np.clip(gray(sw('oak-light'))*hexc('#ecd3ab')*1.1,0,1),2.4/1024),sofa='#b9c2be',curtain='#f1eee8',rug='#f4f1ea',table='#d9b98d',deco=frames([(.7,.8,.6,.8,'#d8b98c',('#f7f4ee','#9fb0a6','#e2c9a4')),(1.5,.8,.6,.8,'#d8b98c',('#f7f4ee','#d9a58c','#58645f'))]),skirt='#ffffff',light=(1.04,1.02,1.0)),
 'minimal':dict(wall=paint('#efefed'),left=D('microcement',2.8/1024),tone='#ececea',floor=D('microcement',3.0/1024),sofa='#ececea',curtain='#dededb',rug='#c9c9c6',table='#1f1f1f',lamp='#111111',skirt='#d9d9d6',pot='#2a2a2a'),
 'japandi':dict(wall=plaster('#ddd2bf'),left=slats('#6f4e35','#2b2019'),tone='#d8ccb8',floor=D('walnut',2.4/1024),sofa='#a99c86',curtain='#e6ddcb',rug='#bfb298',table='#5a3f2b',lamp='#e8dcc2',skirt='#cfc2ab',pot='#4b4038'),
 'loft':dict(wall=brick('#8a5344','#a39a90'),right=(gray(sw('concrete'))*hexc('#d8d4cd')*1.05,2.8/1024),tone='#8a847d',back='#8a847d',floor=D('loft',2.4/1024),sofa='#6b3a20',curtain='#5b5a58',rug='#6d6259',table='#4a3527',ceil='#a9a6a1',skirt='#2a2a2a',lamp='#0f0f0f',pot='#3a3a3a',sc=1.15),
 'neoclassic':dict(wall=paint('#e6ddcf'),deco=mould('#e6ddcf'),decoR=mould('#e6ddcf'),tone='#e4dbcc',floor=D('oak',2.0/1024),sofa='#3e4a5a',curtain='#b9a98f',rug='#e9e2d6',table='#eeeae4',lamp='#c9a24f',skirt='#f7f3ec',pot='#f0ebe2',sc=1.1),
 'mediterranean':dict(wall=plaster('#efe3cf',.02),deco=arch('#2f6690','#8fb0c4'),tone='#f1e7d6',floor=(np.clip(sw('tile-white')*hexc('#d07a52')*1.12,0,1),1.6/1024),sofa='#e9dfcb',curtain='#f5efe3',rug='#3f7298',table='#b98a5c',lamp='#b98a5c',skirt='#efe4d0',pot='#b9603f',light=(.97,1.01,1.04)),
 'eco':dict(wall=plaster('#e4e0d2'),left=plaster('#6f8567',.02),right=plaster('#6f8567',.02),tone='#dfe0cf',floor=D('aged',2.4/1024),sofa='#d8cdb4',curtain='#cfc3a4',rug='#b79f74',table='#8c6e4f',lamp='#8c6e4f',skirt='#d9cfb8',pot='#a0714c'),
 'artdeco':dict(wall=paint('#1f4643'),deco=deco('#1f4643','#d2aa5f'),decoR=deco('#1f4643','#d2aa5f'),tone='#1f4643',floor=(np.clip(gray(sw('marble'))*hexc('#f1e9da')*1.05,0,1),2.8/1024),sofa='#6a2636',curtain='#1b3836',rug='#d8c7a4',table='#c8a15a',lamp='#d2aa5f',skirt='#c8a15a',ceil='#ece4d4',pot='#c8a15a',sc=1.2),
 'contemporary':dict(wall=plaster('#d6c0a4',.02),tone='#dac7ae',floor=(np.clip(gray(sw('microcement'))*hexc('#d9c4a6')*1.25,0,1),3.0/1024),sofa='#efe6d8',curtain='#c9b193',rug='#e9dcc8',table='#d9c6ab',lamp='#a58f78',skirt='#d2bfa6',pot='#8f7a66',deco=frames([(.9,.7,.95,1.2,'#5a4e44',('#efe7dc','#b98d68','#8c7560'))]),light=(.97,1.0,1.03)),
}
if __name__=='__main__':
    names=sys.argv[1:] or list(S); res=[]
    for n in names:
        o=(render(S[n])*255+.5).astype(np.uint8); cv2.imwrite(f'o-{n}.png',o); res.append(cv2.resize(o,(560,376),interpolation=cv2.INTER_AREA)); cv2.putText(res[-1],n,(8,20),0,.6,(0,0,255),1)
    while len(res)%3: res.append(np.zeros_like(res[0]))
    cv2.imwrite('all.png',np.vstack([np.hstack(res[i:i+3]) for i in range(0,len(res),3)]))
