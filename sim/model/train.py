"""Train a four-filter CNN from scratch on sklearn digits. Fixed split and seed."""
from pathlib import Path
import numpy as np
from numpy.lib.stride_tricks import sliding_window_view
from sklearn.datasets import load_digits
from sklearn.model_selection import train_test_split
from reference import infer

ROOT = Path(__file__).resolve().parent


def windows(x):
    return sliding_window_view(x, (3, 3), axis=(-2, -1)).reshape(len(x),196,9)


def forward(x, params):
    w, b, head, offset = params
    conv = x @ w + b
    groups = conv.reshape(-1,7,2,7,2,4).transpose(0,1,3,5,2,4).reshape(-1,7,7,4,4)
    winners = groups.argmax(axis=-1)
    features = groups.max(axis=-1).clip(min=0)
    return features.reshape(-1,196) @ head + offset, features, winners


def train(x, y, rng):
    p = [rng.normal(0,.35,(9,4)), np.full(4,.1), rng.normal(0,.07,(196,10)), np.zeros(10)]
    m = [np.zeros_like(a) for a in p]
    v = [np.zeros_like(a) for a in p]
    step = 0
    for _ in range(40):
        order = rng.permutation(len(y))
        for idx in np.array_split(order, 24):
            logits, feature, winners = forward(x[idx], p)
            prob = np.exp(logits-logits.max(axis=1, keepdims=True))
            grad = prob / prob.sum(axis=1,keepdims=True)
            grad[np.arange(len(idx)), y[idx]] -= 1
            grad /= len(idx)
            df = (grad @ p[2].T).reshape(feature.shape) * (feature > 0)
            groups = np.zeros((*df.shape,4))
            np.put_along_axis(groups,winners[...,None],df[...,None],axis=-1)
            dc = groups.reshape(-1,7,7,4,2,2).transpose(0,1,4,2,5,3).reshape(-1,196,4)
            grads = [x[idx].reshape(-1,9).T @ dc.reshape(-1,4), dc.sum(axis=(0,1)),
                     feature.reshape(-1,196).T @ grad, grad.sum(axis=0)]
            step += 1
            for i,g in enumerate(grads):
                m[i] = .9*m[i]+.1*g
                v[i] = .999*v[i]+.001*g*g
                p[i] -= .003*(m[i]/(1-.9**step))/(np.sqrt(v[i]/(1-.999**step))+1e-8)
    return p


def main():
    data = load_digits()
    images = np.repeat(np.repeat(data.images.astype(int)*4,2,axis=1),2,axis=2)
    train_ids, test_ids = train_test_split(np.arange(len(images)),test_size=.2,
                                           stratify=data.target,random_state=88)
    x = windows(images/64.)
    params = train(x[train_ids],data.target[train_ids],np.random.default_rng(88))
    w,b,head,offset = params
    logits,_,_ = forward(x[test_ids],params)
    _,feature,_ = forward(x[train_ids],params)
    sy = np.percentile(feature,99.9)/127
    # Largest integer shift whose derived weight scale still fits the filter.
    shifts = np.floor(np.log2(sy*64*127/np.abs(w).max(axis=0))).astype(int).clip(0,31)
    sw = sy*64/(2.**shifts)
    kernel = np.rint(w/sw).clip(-127,127).T.astype(int).reshape(4,3,3)
    bias = np.rint(b*64/sw).astype(int)
    sh = np.max(np.abs(head))/127
    hq = np.rint(head/sh).astype(int)
    bq = np.rint(offset/(sy*sh)).astype(int)
    output = []
    for idx in test_ids:
        feats = [infer(images[idx],kernel[k],bias[k],int(shifts[k]))[2] for k in range(4)]
        output.append(np.stack(feats,axis=-1).reshape(196))
    output = np.array(output)
    pred = (output @ hq + bq).argmax(axis=1)
    # First sample in the fixed test split, without filtering by correctness.
    idx = test_ids[0]
    np.savez(ROOT/'trained.npz',kernel=kernel,bias=bias,shift=shifts,image=images[idx],
             head=hq,offset=bq,features=output[0],sx=1/64,sy=sy,sw=sw,head_scale=sh)
    metrics=dict(dataset='sklearn digits',seed=88,train=len(train_ids),test=len(test_ids),
                 float_correct=int((logits.argmax(axis=1)==data.target[test_ids]).sum()),
                 integer_correct=int((pred==data.target[test_ids]).sum()),
                 demo_label=int(data.target[idx]),demo_integer_prediction=int(pred[0]))
    print(metrics)


if __name__=='__main__':
    main()
