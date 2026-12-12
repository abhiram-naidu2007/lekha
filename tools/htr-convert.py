import sys, json, struct, pickle, zipfile
import numpy as np

class Dummy:
    def __init__(self, *a, **k): self.a = a
    def __setstate__(self, s): pass
    def __call__(self, *a, **k): return Dummy()

def load_state_dict(path):
    z = zipfile.ZipFile(path)
    names = z.namelist()
    root = names[0].split("/")[0]
    class U(pickle.Unpickler):
        def find_class(self, mod, name):
            if mod == "torch._utils" and name == "_rebuild_tensor_v2":
                def rebuild(storage, offset, size, stride, *rest):
                    arr = np.lib.stride_tricks.as_strided(storage[offset:], shape=size, strides=[s * storage.itemsize for s in stride])
                    return np.array(arr)
                return rebuild
            if mod == "collections" and name == "OrderedDict":
                import collections; return collections.OrderedDict
            if mod == "torch" and name in ("FloatStorage", "LongStorage"):
                return name
            return Dummy
        def persistent_load(self, pid):
            _, stype, key, loc, numel = pid
            dt = {"FloatStorage": "<f4", "LongStorage": "<i8"}.get(stype, "<f4")
            return np.frombuffer(z.read(f"{root}/data/{key}"), dtype=dt)
    obj = U(z.open(f"{root}/data.pkl")).load()
    return {k.replace("model.", ""): v for k, v in obj["state_dict"].items()}


ckpt, alpha, out = sys.argv[1:4]
sd = load_state_dict(ckpt)
alphabet = "".join(json.load(open(alpha))["alphabet"]).encode()
parts = []
for l in range(3):
    for sfx in ("", "_reverse"):
        for n in ("weight_ih", "weight_hh", "bias_ih", "bias_hh"):
            parts.append(sd[f"lstm_stack.{n}_l{l}{sfx}"].ravel())
parts += [sd["linear.weight"].ravel(), sd["linear.bias"].ravel()]
flat = np.concatenate(parts).astype("<f4")
with open(out, "wb") as fh:
    fh.write(b"LKHTR1\0\0")
    fh.write(struct.pack("<IIIII", 4, 64, 3, len(alphabet) + 1, len(alphabet)))
    fh.write(alphabet)
    fh.write(flat.tobytes())
print(out, flat.size, "weights")
