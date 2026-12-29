import json,re
v=json.load(open('villa.json'));e=json.load(open('eng.json'))
for l in v['levels']:
    for i,r in enumerate(l['rooms']):
        r['id']=f"r{l['level']}{i}"
        m=re.search(r'pattern: "([^"]*)"',r.pop('fl',''));r['fl']={'pattern':m.group(1)} if m else None
        m=re.search(r'color: "([^"]*)"',r.pop('wl',''));r['wall']=m.group(1) if m else None
json.dump({'levels':v['levels'],'out':v['out'],'plot':v['plot'],'loosePlot':True,'hint':True},open('test/villa.json','w'),ensure_ascii=False)
json.dump(e,open('test/eng.json','w'),ensure_ascii=False)
# простой дом: прямоугольник из комнат, вход с любой стороны, гараж по желанию
def house(name,W,D,cells,door,out,garage=None,h=2.7,up=None):
    T=.15;rooms=[]
    def make(level,cells):
        L=[]
        for i,(n,x0,z0,x1,z1,wins) in enumerate(cells):
            poly=[[x0,z0],[x1,z0],[x1,z1],[x0,z1]];faces=[]
            for (a,b,o) in [((x0,z0),(x1,z0),(0,-1)),((x1,z0),(x1,z1),(1,0)),((x1,z1),(x0,z1),(0,1)),((x0,z1),(x0,z0),(-1,0))]:
                mid=((a[0]+b[0])/2+o[0]*.4,(a[1]+b[1])/2+o[1]*.4);s=any(c[1]<mid[0]<c[3] and c[2]<mid[1]<c[4] for c in cells)
                t=.06 if s else T;u=((b[0]-a[0]),(b[1]-a[1]));l=(u[0]**2+u[1]**2)**.5;u=(u[0]/l,u[1]/l)
                faces.append({'a':a,'b':b,'c':[b[0]+o[0]*t+u[0]*t,b[1]+o[1]*t+u[1]*t],'d':[a[0]+o[0]*t-u[0]*t,a[1]+o[1]*t-u[1]*t],'s':s,'o':o})
            op=[]
            for w in wins:
                k,x,z,xx,zz=w[:5];hh=w[5] if len(w)>5 else (2.1 if k=='door' else 1.4);el=w[6] if len(w)>6 else (0 if k=='door' else .85)
                op.append({'k':k,'a':[x,z],'b':[xx,zz],'h':hh,'e':el,'leaf':k=='door'})
            L.append({'id':f'{level}{i}','name':n,'h':h,'poly':poly,'faces':faces,'open':op,'fur':[],'fl':None,'wall':None})
        return L
    lv=[{'level':1,'rooms':make(1,cells)}]
    if up: lv.append({'level':2,'rooms':make(2,up)})
    json.dump({'levels':lv,'out':out,'plot':[-10,-10,W+10,D+10],'loosePlot':True},open(f'test/{name}.json','w'),ensure_ascii=False)
# дача 8×6 в один этаж, вход снизу
house('dacha',8,6,[('Кухня',0,0,4,6,[('window',.8,0,2.4,0),('window',0,2,0,3.6),('door',2.6,6,3.5,6),('window',.5,6,1.9,6)]),('Комната',4,0,8,6,[('window',5,0,7,0),('window',8,2,8,4),('window',4.8,6,7.2,6),('door',4,2.6,4,3.4)])],None,[0,1])
# дом 12×9 в два этажа, вход слева (−x), гараж смотрит туда же
up=[('Спальня',0,0,6,9,[('window',0,2,0,4),('window',2,0,4,0),('window',0,6,0,7.6)]),('Детская',6,0,12,9,[('window',12,2,12,5),('window',8,9,10.5,9)])]
house('left',12,9,[('Гараж',0,0,5,4,[('door',0,.6,0,3.4,2.2)]),('Прихожая',0,4,5,9,[('door',0,5.6,0,6.6),('window',0,7.4,0,8.6)]),('Гостиная',5,0,12,9,[('window',12,1,12,7,2.3,.05),('window',6,9,10,9,2.3,.05),('window',7,0,10,0),('door',5,6,5,6.9)])],None,[-1,0],up=up)
# большой дом, вход сверху (−y)
house('north',18,11,[('Холл',0,0,6,11,[('door',2.4,0,3.4,0),('window',0,3,0,5)]),('Кухня‑гостиная',6,0,18,11,[('window',7,0,12,0,2.4,.05),('window',13,0,17,0,2.4,.05),('window',18,3,18,8),('door',6,5,6,6)])],None,[0,-1])
