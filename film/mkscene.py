import sys; from hand import *
from concurrent.futures import ProcessPoolExecutor
P={
'A':('src/A.png',[(0,.75),(.12,.66),(.17,.55),(.28,.42),(.33,.42),(.33,.3),(.68,.3),(.68,.44),(.74,.5),(.74,.7),(.66,.71),(.52,.71),(.3,.83),(.15,1),(0,1)],
  [[(.02,.95),(.08,.78),(.17,.68),(.2,.57),(.27,.49),(.33,.46),(.33,.7),(.45,.71),(.3,.79),(.2,.86),(.12,.97)],[(.66,.52),(.71,.53),(.66,.55)],[(.66,.575),(.705,.585),(.66,.6)],[(.66,.63),(.7,.64),(.66,.655)]]),
'C':('src/C.jpg',[(0,.83),(.11,.78),(.12,.6),(.25,.46),(.31,.46),(.31,.29),(.69,.29),(.69,.5),(.77,.52),(.77,.72),(.63,.75),(.5,.84),(.35,.92),(.27,1),(0,1)],
  [[(.02,.95),(.14,.8),(.15,.62),(.23,.53),(.29,.49),(.31,.6),(.31,.745),(.56,.745),(.5,.8),(.33,.9),(.22,1),(.05,1)],[(.69,.535),(.74,.55),(.69,.575)],[(.69,.605),(.73,.62),(.69,.64)],[(.69,.665),(.725,.68),(.69,.705)]]),
'E':('src/E.jpg',[(0,.83),(.01,.75),(.1,.68),(.13,.56),(.26,.43),(.31,.42),(.33,.29),(.68,.29),(.68,.5),(.77,.51),(.77,.69),(.65,.71),(.6,.73),(.42,.83),(.32,.92),(.26,1),(0,1)],
  [[(.02,.86),(.05,.8),(.13,.68),(.16,.58),(.24,.49),(.29,.44),(.33,.46),(.335,.7),(.5,.72),(.38,.81),(.3,.89),(.2,1),(.02,1)],[(.67,.515),(.74,.53),(.68,.56)],[(.67,.58),(.73,.6),(.67,.625)],[(.67,.64),(.72,.66),(.68,.68)]]),
}
def run(k):
    f,hull,fg=P[k]; im=cv2.cvtColor(cv2.imread(f),cv2.COLOR_BGR2RGB); h,w=im.shape[:2]; q,m=quad(im)
    M=np.full((h//3,w//3),cv2.GC_BGD,np.uint8); hs=[w//3,h//3]; po=lambda p:np.int32(np.array(p)*hs)
    cv2.fillPoly(M,[po(hull)],cv2.GC_PR_FGD)
    for p in fg: cv2.fillPoly(M,[po(p)],cv2.GC_FGD)
    c=q.mean(0); e=(c+(q-c)*[1.06,1.026]); d=[]
    for i in range(4):
        for j,u in ((3,.13 if i%2==0 else .29),(1,.29 if i%2==0 else .13)): d.append(e[i]+(e[(i+j)%4]-e[i])*(.13 if abs(e[(i+j)%4][1]-e[i][1])>500 else .29))
    cv2.fillPoly(M,[np.int32(np.array(d)/3)],cv2.GC_FGD); out=np.ones_like(M); cv2.fillPoly(out,[np.int32((c+(q-c)*[1.09,1.04])/3)],0)
    s=cv2.resize(im,(w//3,h//3),interpolation=cv2.INTER_AREA); cv2.grabCut(s[:,:,::-1].copy(),M,None,np.zeros((1,65)),np.zeros((1,65)),8,cv2.GC_INIT_WITH_MASK)
    r=((M==1)|(M==3)).astype(np.uint8); r=cv2.morphologyEx(r,cv2.MORPH_OPEN,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(13,13))); n,l,st,_=cv2.connectedComponentsWithStats(r); r=(l==l[int(c[1]/3),int(c[0]/3)]).astype(np.uint8)
    inv=(1-r).astype(np.uint8); n,l,st,_=cv2.connectedComponentsWithStats(inv)
    for i in range(1,n):
        if st[i,4]<1500: r[l==i]=1
    a=cv2.GaussianBlur(cv2.resize(r*255,(w,h),interpolation=cv2.INTER_CUBIC),(0,0),3).astype(np.float32); a=np.clip((a-128)*2.2+100,0,255).astype(np.uint8)
    # зелёные отсветы и сам экран
    f_=im.astype(np.float32); g=cv2.dilate(m,np.ones((25,25),np.uint8))>0; ex=np.maximum(0,f_[...,1]-np.maximum(f_[...,0],f_[...,2])); f_[...,1]-=np.where(g,ex,0); f_[m>0]=(6,6,7)
    hand=np.dstack([np.clip(f_,0,255).astype(np.uint8),a])
    if k=='C':
        H=cv2.cvtColor(cv2.imread('look/hero.jpg'),cv2.COLOR_BGR2RGB); z=1.42; H=cv2.resize(H,None,fx=z,fy=z,interpolation=cv2.INTER_CUBIC); x0=int(1235*z-w/2); oy=int(.60*h-905*z); H=H[:,x0:x0+w]
        H=cv2.copyMakeBorder(H,oy,0,0,0,cv2.BORDER_REPLICATE); H=H[:h]; H=np.concatenate([H,np.zeros((h-len(H),w,3),np.uint8)]) if len(H)<h else H
        top=cv2.GaussianBlur(H,(0,0),sigmaX=90,sigmaY=30); t=np.clip((oy+40-np.arange(h))/120,0,1)[:,None,None]; H=(H*(1-t)+top*t)
        low=im.copy(); rr=cv2.dilate(r,np.ones((13,13),np.uint8)); lw=cv2.resize(low,(w//3,h//3)); lw=cv2.inpaint(lw,rr,5,cv2.INPAINT_TELEA); lw=cv2.resize(lw,(w,h),interpolation=cv2.INTER_CUBIC)
        lw=lw.astype(np.float32); y=np.clip((np.arange(h)-.625*h)/(.05*h),0,1)[:,None,None]; H=cv2.GaussianBlur(H.astype(np.float32),(0,0),3.2); bg=(H*(1-y)+lw*y)
    else:
        rr=cv2.dilate(r,np.ones((13,13),np.uint8)); lw=cv2.inpaint(cv2.resize(im,(w//3,h//3)),rr,5,cv2.INPAINT_TELEA); lw=cv2.resize(lw,(w,h),interpolation=cv2.INTER_CUBIC); e=cv2.GaussianBlur(cv2.resize(rr*255,(w,h)),(0,0),4)[...,None]/255.; bg=im*(1-e)+lw*e
    bg=np.clip(bg,0,255).astype(np.uint8); np.savez(f'sc/{k}.npz',hand=hand,bg=bg,q=q)
    af=a[...,None]/255.; return np.hstack([cv2.resize(x,(540,967),interpolation=cv2.INTER_AREA) for x in ((bg*(1-af)+hand[...,:3]*af).astype(np.uint8),(np.full_like(bg,(255,0,255))*(1-af)+hand[...,:3]*af).astype(np.uint8))])
if __name__=='__main__':
    with ProcessPoolExecutor(3) as e: o=list(e.map(run,'ACE'))
    cv2.imwrite('look/sc.jpg',np.hstack(o)[:,:,::-1])
