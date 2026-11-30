"""Общие нейросети на видеокарте: увеличение (Real‑ESRGAN ×4, BSD‑3) и глубина (Depth Anything V2 Small, Apache‑2.0).

Модели грузятся один раз на процесс и работают в fp16.
"""
import numpy as np
import torch
import torch.nn.functional as F
from PIL import Image

dev = torch.device("cuda")
_sr = None
_depth = None


def to_tensor(img):
    return torch.from_numpy(np.asarray(img.convert("RGB"))).to(dev).permute(2, 0, 1).unsqueeze(0).float() / 255


def to_image(t):
    return Image.fromarray(t[0].clamp(0, 1).permute(1, 2, 0).mul(255).round().byte().cpu().numpy())


def esrgan4(x, tile=512, pad=16):
    """×4 по плиткам с перекрытием (чтобы влезало в память и не было швов)."""
    global _sr
    if _sr is None:
        from spandrel import ModelLoader
        _sr = ModelLoader().load_from_file("/home/ubuntu/models/RealESRGAN_x4plus.pth").model.to(dev).eval().half()
    _, _, H, W = x.shape
    out = torch.empty((1, 3, H * 4, W * 4), dtype=torch.float16, device=dev)
    xh = x.half()
    with torch.no_grad():
        for y0 in range(0, H, tile):
            for x0 in range(0, W, tile):
                y1, x1 = min(H, y0 + tile), min(W, x0 + tile)
                ya, xa, yb, xb = max(0, y0 - pad), max(0, x0 - pad), min(H, y1 + pad), min(W, x1 + pad)
                part = _sr(xh[:, :, ya:yb, xa:xb])
                oy, ox = (y0 - ya) * 4, (x0 - xa) * 4
                out[:, :, y0 * 4:y1 * 4, x0 * 4:x1 * 4] = part[:, :, oy:oy + (y1 - y0) * 4, ox:ox + (x1 - x0) * 4]
    return out.float()


def enhance(img, width, keep=0.18, sharpen=0.25):
    """Чёткая версия кадра нужной ширины: Real‑ESRGAN ×4 → обратно до `width` (сверхвыборка — без «пластика»),
    с долей исходных деталей `keep` и лёгким повышением резкости."""
    x = to_tensor(img)
    _, _, H, W = x.shape
    height = round(width * H / W)
    big = esrgan4(x)
    sr = F.interpolate(big, size=(height, width), mode="bicubic", antialias=True, align_corners=False)
    del big
    base = F.interpolate(x, size=(height, width), mode="bicubic", antialias=True, align_corners=False)
    y = sr * (1 - keep) + base * keep
    if sharpen > 0:
        blur = F.avg_pool2d(F.pad(y, (2, 2, 2, 2), mode="replicate"), 5, stride=1)
        y = y + sharpen * (y - blur)
    torch.cuda.empty_cache()
    return to_image(y)


def disparity(img, short=728):
    """Относительная обратная глубина (больше — ближе) размером с кадр."""
    global _depth
    if _depth is None:
        from transformers import AutoModelForDepthEstimation
        _depth = AutoModelForDepthEstimation.from_pretrained("depth-anything/Depth-Anything-V2-Small-hf").to(dev).eval().half()
    W, H = img.size
    s = short / min(W, H)
    w, h = max(14, round(W * s / 14) * 14), max(14, round(H * s / 14) * 14)
    x = F.interpolate(to_tensor(img), size=(h, w), mode="bicubic", antialias=True, align_corners=False)
    mean = torch.tensor([0.485, 0.456, 0.406], device=dev)[None, :, None, None]
    std = torch.tensor([0.229, 0.224, 0.225], device=dev)[None, :, None, None]
    with torch.no_grad():
        pred = _depth(pixel_values=((x - mean) / std).half()).predicted_depth
    pred = F.interpolate(pred[:, None].float(), size=(H, W), mode="bicubic", align_corners=False)[0, 0]
    return pred.cpu().numpy()


_ade = None


def segment_ade(img, long_side=1024):
    """Классы ADE20K для каждого пикселя (OneFormer Swin‑L, MIT): стены, пол, небо, люди, машины…"""
    global _ade
    from transformers import AutoProcessor, OneFormerForUniversalSegmentation
    if _ade is None:
        name = "shi-labs/oneformer_ade20k_swin_large"
        _ade = (AutoProcessor.from_pretrained(name), OneFormerForUniversalSegmentation.from_pretrained(name).to(dev).eval().half())
    proc, model = _ade
    W, H = img.size
    k = min(1.0, long_side / max(W, H))
    small = img.resize((round(W * k), round(H * k)), Image.LANCZOS) if k < 1 else img
    inputs = proc(images=small, task_inputs=["semantic"], return_tensors="pt").to(dev)
    inputs["pixel_values"] = inputs["pixel_values"].half()
    with torch.no_grad():
        out = model(**inputs)
    return proc.post_process_semantic_segmentation(out, target_sizes=[small.size[::-1]])[0].cpu().numpy().astype(np.int32)
