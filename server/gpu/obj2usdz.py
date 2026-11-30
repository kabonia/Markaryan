#!/usr/bin/env python3
"""OBJ с фототекстурой (OpenMVS) → USDZ для iPhone: Y вверх, метры, UsdPreviewSurface.
  obj2usdz.py model.obj out.usdz [--scale-to METRES]   (наибольший габарит модели после масштаба)"""
import argparse, os, shutil, tempfile
import numpy as np, trimesh
from pxr import Usd, UsdGeom, UsdShade, Sdf, Gf, UsdUtils, Vt

def meshes(path):
    loaded = trimesh.load(path, process=False)
    return list(loaded.geometry.values()) if isinstance(loaded, trimesh.Scene) else [loaded]

def clean(part, keep_ratio=0.01):
    """Убрать летающие обрывки: оставить связные куски не меньше 1 % самого большого (по граням).
    Связность — по положению вершин (швы текстуры дублируют вершины, но не рвут поверхность)."""
    if len(part.faces) < 2000:
        return part
    probe = trimesh.Trimesh(vertices=part.vertices.copy(), faces=part.faces.copy(), process=False)
    probe.merge_vertices()
    labels = trimesh.graph.connected_component_labels(probe.face_adjacency, node_count=len(probe.faces))
    counts = np.bincount(labels)
    keep = (counts >= max(80, keep_ratio * counts.max()))[labels]
    if keep.all():
        return part
    part.update_faces(keep)
    part.remove_unreferenced_vertices()
    return part


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("obj"); ap.add_argument("out"); ap.add_argument("--scale-to", type=float, default=0)
    ap.add_argument("--no-clean", action="store_true")
    a = ap.parse_args()
    parts = meshes(a.obj)
    if not a.no_clean:
        before = sum(len(p.faces) for p in parts)
        parts = [clean(p) for p in parts]
        print("обрывков убрано, граней:", before - sum(len(p.faces) for p in parts))
    # COLMAP: Y вниз, Z вперёд → USD: Y вверх (поворот на 180° вокруг X).
    allv = np.vstack([p.vertices for p in parts]) * np.array([1, -1, -1])
    lo, hi = allv.min(0), allv.max(0)
    scale = a.scale_to / max(1e-9, (hi - lo).max()) if a.scale_to > 0 else 1.0
    centre = np.array([(lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2])   # середина и низ модели — в ноль
    tmp = tempfile.mkdtemp()
    stage = Usd.Stage.CreateNew(os.path.join(tmp, "model.usdc"))
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y); UsdGeom.SetStageMetersPerUnit(stage, 1.0)
    root = UsdGeom.Xform.Define(stage, "/Model"); stage.SetDefaultPrim(root.GetPrim())
    for k, part in enumerate(parts):
        v = (part.vertices * np.array([1, -1, -1]) - centre) * scale
        f = np.asarray(part.faces)
        mesh = UsdGeom.Mesh.Define(stage, f"/Model/Mesh{k}")
        mesh.CreatePointsAttr(Vt.Vec3fArray.FromNumpy(v.astype(np.float32)))
        mesh.CreateFaceVertexCountsAttr(Vt.IntArray([3] * len(f)))
        mesh.CreateFaceVertexIndicesAttr(Vt.IntArray(f.flatten().tolist()))
        mesh.CreateSubdivisionSchemeAttr(UsdGeom.Tokens.none)
        mat = UsdShade.Material.Define(stage, f"/Model/Material{k}")
        shader = UsdShade.Shader.Define(stage, f"/Model/Material{k}/Surface")
        shader.CreateIdAttr("UsdPreviewSurface")
        shader.CreateInput("roughness", Sdf.ValueTypeNames.Float).Set(0.85)
        uv = getattr(part.visual, "uv", None)
        image = getattr(getattr(part.visual, "material", None), "image", None)
        if uv is not None and image is not None:
            st = UsdGeom.PrimvarsAPI(mesh).CreatePrimvar("st", Sdf.ValueTypeNames.TexCoord2fArray, UsdGeom.Tokens.vertex)
            st.Set(Vt.Vec2fArray.FromNumpy(np.asarray(uv, dtype=np.float32)))
            name = f"texture{k}.jpg"
            image.convert("RGB").save(os.path.join(tmp, name), quality=92)
            reader = UsdShade.Shader.Define(stage, f"/Model/Material{k}/St")
            reader.CreateIdAttr("UsdPrimvarReader_float2")
            reader.CreateInput("varname", Sdf.ValueTypeNames.Token).Set("st")
            tex = UsdShade.Shader.Define(stage, f"/Model/Material{k}/Texture")
            tex.CreateIdAttr("UsdUVTexture")
            tex.CreateInput("file", Sdf.ValueTypeNames.Asset).Set(name)
            tex.CreateInput("st", Sdf.ValueTypeNames.Float2).ConnectToSource(reader.ConnectableAPI(), "result")
            tex.CreateOutput("rgb", Sdf.ValueTypeNames.Float3)
            shader.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).ConnectToSource(tex.ConnectableAPI(), "rgb")
        else:
            shader.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).Set(Gf.Vec3f(0.8, 0.8, 0.8))
        mat.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(), "surface")
        UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(mat)
    stage.GetRootLayer().Save()
    UsdUtils.CreateNewUsdzPackage(os.path.join(tmp, "model.usdc"), a.out)
    shutil.rmtree(tmp, ignore_errors=True)
    print("usdz", a.out, "частей", len(parts), "масштаб", round(scale, 4))

main()
