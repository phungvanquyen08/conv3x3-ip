"""Emit signed decimal tokens for $fscanf. No FPGA timing assumptions in the oracle."""
import argparse
from pathlib import Path
import numpy as np
from reference import infer


def cases(rng):
    ramp = np.arange(-128, 128).reshape(16, 16)
    centre = np.zeros((3, 3), dtype=int)
    centre[1, 1] = 1
    zeros = np.zeros_like(ramp)
    yield 'ramp_identity', ramp, centre, 0, 0
    for tap in range(9):
        k = np.zeros_like(centre)
        k.flat[tap] = 1
        yield f'tap_{tap}', ramp, k, 0, 0
    for i in range(4):
        im = zeros.copy()
        im[5+i//2, 5+i%2] = 111
        yield f'pool_winner_{i}', im, centre, 0, 0
    for x, w, b, s in [(-128,-128,0,11),(-128,127,0,0),(127,127,2**31-1,31),
                        (-128,127,-2**31,31),(0,0,1,1),(0,0,253,1),
                        (0,0,255,1),(0,0,-1,0),(0,0,0,0)]:
        yield f'extreme_{x}_{w}_{b}_{s}', np.full_like(ramp,x), np.full_like(centre,w), b,s
    for i in range(64):
        yield f'random_{i}', rng.integers(-128,128,(16,16)), rng.integers(-128,128,(3,3)), int(rng.integers(-50000,50001)), (i % 32)


def trained_test_cases(m):
    from sklearn.datasets import load_digits
    from sklearn.model_selection import train_test_split
    data = load_digits()
    _, ids = train_test_split(np.arange(len(data.target)), test_size=.2,
                              stratify=data.target, random_state=88)
    for idx in ids:
        image = np.repeat(np.repeat(data.images[idx].astype(int)*4,2,axis=0),2,axis=1)
        for k in range(4):
            yield (f'digit_{idx}_filter_{k}', image, m['kernel'][k],
                   int(m['bias'][k]), int(m['shift'][k]))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('out', type=Path)
    parser.add_argument('--all-digits', action='store_true')
    args = parser.parse_args()
    items = list(cases(np.random.default_rng(88)))
    demo = Path(__file__).resolve().parent / 'trained.npz'
    if not demo.is_file():
        parser.error('Missing trained.npz. Run train.py first.')
    # One file for both simulators. The second section exercises START=3.
    with np.load(demo) as m:
        for k in range(4):
            items.append((f'trained_{k}', m['image'], m['kernel'][k],
                          int(m['bias'][k]), int(m['shift'][k])))
        if args.all_digits:
            items.extend(trained_test_cases(m))
        groups = [('demo', m['image'], m['kernel'], m['bias'], m['shift'])]
        if args.all_digits:
            groups += [(tag, im, m['kernel'], m['bias'], m['shift'])
                       for tag, im, *_ in items if tag.startswith('digit_') and tag.endswith('_filter_0')]
    rng = np.random.default_rng(3521)
    for i in range(32):
        groups.append((f'mixed_{i}',rng.integers(-128,128,(16,16)),
                       rng.integers(-128,128,(4,3,3)),rng.integers(-40000,40001,4),
                       (np.arange(4)*7+i)%32))
    with args.out.open('w') as f:
        print(len(items), file=f)
        for name, image, weights, bias, shift in items:
            print(name, bias, shift, file=f)
            for array in (image, weights, *infer(image,weights,bias,shift)):
                print(*array.ravel(),file=f)

        print(len(groups), file=f)
        for name, image, kernels, biases, shifts in groups:
            print(name, *image.ravel(), file=f)
            for k in range(4):
                b, s = int(biases[k]), int(shifts[k])
                print(b, s, *kernels[k].ravel(), file=f)
                for arr in infer(image, kernels[k], b, s):
                    print(*arr.ravel(), file=f)


if __name__ == '__main__':
    main()
