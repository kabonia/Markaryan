# рука с телефоном: углы экрана, вырез руки, фон без руки не нужен — фон берём отдельно или размываем
import cv2,numpy as np,sys
def quad(a):
    a=a.astype(np.int16); m=((a[...,1]>110)&(a[...,1]>1.55*a[...,0])&(a[...,1]>1.55*a[...,2])).astype(np.uint8)
    m=cv2.morphologyEx(m,cv2.MORPH_OPEN,np.ones((9,9),np.uint8)); n,l,st,_=cv2.connectedComponentsWithStats(m); i=1+np.argmax(st[1:,4]); m=(l==i).astype(np.uint8)
    c=max(cv2.findContours(m,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE)[0],key=len)[:,0].astype(np.float32); x,y,w,h=st[i][:4]
    def side(p): vx,vy,x0,y0=cv2.fitLine(p,cv2.DIST_HUBER,0,.01,.01).ravel(); return vx,vy,x0,y0
    my=(c[:,1]>y+.25*h)&(c[:,1]<y+.75*h); mx=(c[:,0]>x+.3*w)&(c[:,0]<x+.7*w)
    L=side(c[my&(c[:,0]<x+w/2)]);R=side(c[my&(c[:,0]>x+w/2)]);T=side(c[mx&(c[:,1]<y+h/2)]);B=side(c[mx&(c[:,1]>y+h/2)])
    def X(a,b): A=np.array([[a[0],-b[0]],[a[1],-b[1]]]); s=np.linalg.solve(A,[b[2]-a[2],b[3]-a[3]]); return [a[2]+a[0]*s[0],a[3]+a[1]*s[0]]
    return np.array([X(L,T),X(R,T),X(R,B),X(L,B)]),m
def cut(im,q,m,k,fg,bg):
    # GrabCut на уменьшенной картинке: телефон — точно рука, полигон fg — точно рука, bg — точно фон
    s=cv2.resize(im,None,fx=k,fy=k,interpolation=cv2.INTER_AREA); M=np.full(s.shape[:2],cv2.GC_PR_BGD,np.uint8)
    ph=cv2.dilate(cv2.resize(m,(s.shape[1],s.shape[0]),interpolation=cv2.INTER_NEAREST),np.ones((9,9),np.uint8))
    for p in bg: cv2.fillPoly(M,[np.int32(np.array(p)*[s.shape[1],s.shape[0]])],cv2.GC_BGD)
    for p,v in fg: cv2.fillPoly(M,[np.int32(np.array(p)*[s.shape[1],s.shape[0]])],v)
    M[ph>0]=cv2.GC_FGD
    cv2.grabCut(s[:,:,::-1].copy(),M,None,np.zeros((1,65)),np.zeros((1,65)),6,cv2.GC_INIT_WITH_MASK)
    r=((M==1)|(M==3)).astype(np.uint8); r=cv2.morphologyEx(r,cv2.MORPH_OPEN,np.ones((5,5),np.uint8)); n,l,st,_=cv2.connectedComponentsWithStats(r); i=l[int(q[:,1].mean()*k),int(q[:,0].mean()*k)]; r=(l==i).astype(np.uint8)
    r=cv2.morphologyEx(r,cv2.MORPH_CLOSE,np.ones((7,7),np.uint8))
    return r
if __name__=='__main__':
    o=[]
    P={'A.png':([[(.16,1),(.30,.62),(.37,.50),(.45,.70),(.30,1)],[(.30,.62),(.34,.50),(.34,.42),(.40,.42),(.40,.72)]],),}
    for f in ('A.png','C.jpg','E.jpg'):
        im=cv2.cvtColor(cv2.imread('src/'+f),cv2.COLOR_BGR2RGB); q,m=quad(im); print(f,(q/[1536,2752]).round(3).tolist()); d=im.copy(); cv2.polylines(d,[np.int32(q)],True,(255,0,0),6)
        for x in range(0,10): cv2.line(d,(int(x*153.6),0),(int(x*153.6),2752),(255,255,255),1); cv2.line(d,(0,int(x*275.2)),(1536,int(x*275.2)),(255,255,255),1); cv2.putText(d,str(x),(int(x*153.6)+4,40),0,1.4,(255,255,0),3); cv2.putText(d,str(x),(4,int(x*275.2)+40),0,1.4,(255,255,0),3)
        o.append(cv2.resize(d,(768,1376),interpolation=cv2.INTER_AREA))
    cv2.imwrite('look/hand.jpg',np.hstack(o)[:,:,::-1])
