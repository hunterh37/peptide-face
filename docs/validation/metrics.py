"""Image metrics for facelab outputs. usage: metrics.py <indir> <outdir> -> metrics.json"""
import cv2, numpy as np, json, sys, math
IN, OUT = sys.argv[1], sys.argv[2]
SUBJ = ["venezuelan","gambian","laughing","woman","man"]
PEP = {"collagen":(20,7,12,10,6,8,4),"ghk-cu":(15,10,6,15,15,12,6),"argireline":(30,0,0,5,0,4,2),
       "matrixyl":(15,5,4,10,4,12,6),"bpc-157":(0,0,0,0,0,12,6)}
def L(p): return cv2.cvtColor(cv2.imread(p), cv2.COLOR_BGR2LAB).astype(np.float32)
def metrics(lab, zr, sk, W):
    l = lab[...,0]; s1,s2,s3 = W*.0035, W*.016, W*.055
    b1,b2,b3 = (cv2.GaussianBlur(l,(0,0),s) for s in (s1,s2,s3))
    mid = b1-b2; fine = l-b1
    wr = (np.clip(-mid,0,None)*zr).sum()/zr.sum()
    tx = math.sqrt(((fine**2)*sk).sum()/sk.sum())
    ch = np.stack([cv2.GaussianBlur(lab[...,c],(0,0),s2)-cv2.GaussianBlur(lab[...,c],(0,0),s3) for c in (1,2)])
    ev = math.sqrt(((ch**2).sum(0)*sk).sum()/sk.sum())
    return wr, tx, ev
def prog(w, ref, tau): return (1-math.exp(-w/tau))/(1-math.exp(-ref/tau))
res = {}
W_ = {"venezuelan":579,"gambian":1062,"laughing":582,"woman":769,"man":807}
for n in SUBJ:
    z = cv2.imread(f"{OUT}/{n}_zones.png").astype(np.float32)/255
    zr, sk = z[...,2], z[...,1]
    base = metrics(L(f"{OUT}/{n}_bpc-157_w13.jpg"), zr, sk, W_[n])  # zero-dose control, same pipeline + JPEG
    for p,(wr,el,hy,tx,ev,ref,tau) in PEP.items():
        for tag in ["w2","w4","w13","w26","w13_hi"]:
            m = metrics(L(f"{OUT}/{n}_{p}_{tag}.jpg"), zr, sk, W_[n])
            ch = [round(float(100*(b-a)/b),1) for a,b in zip(m,base)]
            res.setdefault(p,{}).setdefault(n,{})[tag] = dict(wrinkle=ch[0], texture=ch[1], evenness=ch[2])
    for p,(wr,el,hy,tx,ev,ref,tau) in PEP.items():
        res[p]["target_w13"] = dict(wrinkle=round(wr*prog(13,ref,tau),1), texture=round(tx*prog(13,ref,tau),1), evenness=round(ev*prog(13,ref,tau),1))
json.dump(res, open(f"{OUT}/metrics.json","w"), indent=1)
for p in PEP:
    print(p, "target", res[p]["target_w13"], "| calibrated", res[p]["venezuelan"]["w13"], "| upper", res[p]["venezuelan"]["w13_hi"])
