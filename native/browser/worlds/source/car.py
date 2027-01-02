import json,struct,numpy as np,fast_simplification as fs,sys
from scipy.spatial import cKDTree
d=open('dl/CarConcept.glb','rb').read();n=struct.unpack('<I',d[12:16])[0];J=json.loads(d[20:20+n]);B=d[28+n:]
CT={5121:np.uint8,5123:np.uint16,5125:np.uint32,5126:np.float32,5120:np.int8,5122:np.int16};NC={'SCALAR':1,'VEC2':2,'VEC3':3,'VEC4':4}
def acc(i):
    a=J['accessors'][i];v=J['bufferViews'][a['bufferView']];t=np.dtype(CT[a['componentType']]);c=NC[a['type']];s=v.get('byteStride',t.itemsize*c);o=v.get('byteOffset',0)+a.get('byteOffset',0)
    raw=np.frombuffer(B,np.uint8);idx=o+np.arange(a['count'])[:,None]*s+np.arange(t.itemsize*c)[None];x=raw[idx].copy().view(t).reshape(-1,c)
    if a.get('normalized'): x=x.astype(np.float32)/np.iinfo(t).max
    return x
def M(x):
    if 'matrix' in x: return np.array(x['matrix']).reshape(4,4).T
    m=np.eye(4);q=x.get('rotation',[0,0,0,1]);X,Y,Z,W=q
    R=np.array([[1-2*(Y*Y+Z*Z),2*(X*Y-Z*W),2*(X*Z+Y*W)],[2*(X*Y+Z*W),1-2*(X*X+Z*Z),2*(Y*Z-X*W)],[2*(X*Z-Y*W),2*(Y*Z+X*W),1-2*(X*X+Y*Y)]])
    m[:3,:3]=R*np.array(x.get('scale',[1,1,1]));m[:3,3]=x.get('translation',[0,0,0]);return m
G={'paint':[11],'trim':[10],'black':[0,2,19],'glass':[1,15],'chrome':[20,17],'rim':[21],'tire':[18],'head':[14],'tail':[13,12]}
mat={m:k for k,v in G.items() for m in v};out={k:[[],[],[],0] for k in G}
def walk(i,P):
    x=J['nodes'][i];W=P@M(x);nm=x.get('name') or ''
    if 'mesh' in x and not nm.startswith(('Interior','Engine','License','BodyWindshieldWipers','BodyHoodInterior','Axles')) and 'BrakePad' not in nm:
        for p in J['meshes'][x['mesh']]['primitives']:
            k=mat.get(p.get('material'))
            if not k: continue
            v=acc(p['attributes']['POSITION'])@W[:3,:3].T+W[:3,3];N=acc(p['attributes']['NORMAL'])@np.linalg.inv(W[:3,:3]);N/=np.linalg.norm(N,axis=1,keepdims=True)+1e-9
            f=acc(p['indices']).reshape(-1,3).astype(np.int64)
            if np.linalg.det(W[:3,:3])<0: f=f[:,::-1]
            o=out[k];o[0].append(v);o[1].append(N);o[2].append(f+o[3]);o[3]+=len(v)
    for c in x.get('children',[]): walk(c,W)
for r in J['scenes'][J.get('scene',0)]['nodes']: walk(r,np.eye(4))
keep={'paint':16000,'trim':6500,'black':3500,'glass':3600,'chrome':3200,'rim':9000,'tire':1152,'head':288,'tail':520}
parts=[];blob=b'';allv=np.concatenate([np.concatenate(o[0]) for o in out.values()]);print(allv.min(0),allv.max(0))
lo,hi=allv.min(0),allv.max(0);c=(lo+hi)/2;c[1]=lo[1]
head=np.concatenate(out['head'][0]).mean(0);print('head',head)
sgn=1 if head[2]>c[2] else -1
S=.90
for k,o in out.items():
    v=np.concatenate(o[0]);N=np.concatenate(o[1]);f=np.concatenate(o[2]);v=(v-c)*S
    if sgn<0: v=v*[-1,1,-1];N=N*[-1,1,-1]
    # weld for the simplifier, normals are found again afterwards
    q,inv=np.unique(np.round(v,4),axis=0,return_inverse=True);g=inv.reshape(-1)[f];g=g[(g[:,0]!=g[:,1])&(g[:,1]!=g[:,2])&(g[:,0]!=g[:,2])]
    if len(g)>keep[k]: q,g=fs.simplify(q.astype(np.float32),g.astype(np.int32),target_count=keep[k],agg=4)
    t=cKDTree(v);a,b,e=q[g[:,0]],q[g[:,1]],q[g[:,2]];fn=np.cross(b-a,e-a);fn/=np.linalg.norm(fn,axis=1,keepdims=True)+1e-12
    P=q[g].reshape(-1,3);FN=np.repeat(fn,3,0);_,ix=t.query(P,k=12);cand=N[ix];s=(cand*FN[:,None]).sum(2);near=cand[np.arange(len(P)),s.argmax(1)]
    bad=s.max(1)<.2;near[bad]=FN[bad]
    rec=np.concatenate([np.round(P*10000).astype(np.int32),np.round(near*127).astype(np.int32)],1);u,ii=np.unique(rec,axis=0,return_inverse=True);ii=ii.reshape(-1)
    pos=u[:,:3]; assert np.abs(pos).max()<32767
    start=len(blob);blob+=pos.astype('<i2').tobytes()+u[:,3:].astype('i1').tobytes();
    if len(blob)%4: blob+=b'\0'*(4-len(blob)%4)
    io=len(blob);blob+=ii.astype('<u4').tobytes();parts.append({'name':k,'count':len(u),'at':start,'indices':len(ii),'indexAt':io});print(k,len(f),'->',len(g),len(u))
hv=(np.concatenate(out['head'][0])-c)*S*[sgn,1,sgn];tv=(np.concatenate(out['tail'][0])-c)*S*[sgn,1,sgn]
lights=[]
for V,col,back in((hv,'#dceaff',0),(tv,'#ff2430',1)):
    for s in(1,-1):
        w=V[V[:,0]*s>0];p=w.mean(0);lights.append({'p':[round(float(p[0]),2),round(float(p[1]),2),round(float(p[2])+(-.15 if back else .15),2)],'c':col,'r':.8 if not back else .65,'a':.45,**({'back':1} if back else {})})
json.dump({'parts':parts,'halos':lights},open('car.json','w'));open('car.bin','wb').write(blob);print(len(blob),lights)
