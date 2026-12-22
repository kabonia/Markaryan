"""clips.py [имена…] — перекрасить ролики правилами rules.py, сжать и сделать обложки (последний кадр)."""
import sys,os; from rules import *; from PIL import Image; from concurrent.futures import ProcessPoolExecutor
OUT=OUT_DIR
def one(n):
    c=Clip(O+n+'.mp4'); T=probe(O+n+'.mp4')[3]; v=R[n](c); assert v.shape[0]==T,(n,v.shape,T)
    crf={'shelf-piles':27,'shelf-fence':25}.get(n,22.5 if n.startswith('shelf') else 24); write(OUT+'v/'+n+'.mp4',v,c.fps,crf=crf)
    Image.fromarray((np.clip(v[-1],0,1)*255+.5).astype(np.uint8)).save(OUT+'p/'+n+'.jpg',quality=83,optimize=True,subsampling=0)
    lab=oklab(lin(v)); y=ss(.06,.12,lab[...,2]); A=y.mean((1,2)); j=np.abs(A[2:]-2*A[1:-1]+A[:-2]); f=np.abs(y[1:]-y[:-1]).mean((1,2)); i=int(j.argmax())+1
    return n,os.path.getsize(OUT+'v/'+n+'.mp4'),os.path.getsize(O+n+'.mp4'),os.path.getsize(OUT+'p/'+n+'.jpg'),float(j.max()/max(A.max(),.003)),i,float(np.percentile(f,95)/max(A.max(),.003)),float(A.max())
if __name__=='__main__':
    N=sys.argv[1:] or sorted(R)
    with ProcessPoolExecutor(3) as ex: res=list(ex.map(one,N))
    print('всего ролики %d КБ (было %d КБ), обложки %d КБ'%tuple(sum(r[k] for r in res)/1024 for k in (1,2,3)))
    for r in sorted(res,key=lambda r:-r[4]): print('%-20s %6d (%6d) обл %5d  скачок %.3f @%d  мельк %.3f площадь %.3f'%r)
