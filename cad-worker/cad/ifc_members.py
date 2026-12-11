"""IFC4 для навесов и ферм напрямую через IfcOpenShell (движок IFC самого FreeCAD): у каждого стержня — параметрическое
сечение IfcRectangleHollowProfileDef, выдавленное на длину, плюс длина и масса (Qto). Так файл честнее для производства
(профиль читается как профиль, а не как сетка) и собирается в разы быстрее, чем через BIM-объекты FreeCAD."""
import math

import numpy as np
import ifcopenshell
import ifcopenshell.api

from cad import structure

CLASSES = {"post": "IfcColumn", "chord": "IfcMember", "web": "IfcMember", "purlin": "IfcBeam"}
NAMES = {"post": "Стойка", "chord": "Пояс фермы", "web": "Решётка фермы", "purlin": "Прогон"}
# Набор количеств — по классу элемента (длина и масса есть во всех трёх).
QTOS = {"IfcColumn": "Qto_ColumnBaseQuantities", "IfcBeam": "Qto_BeamBaseQuantities", "IfcMember": "Qto_MemberBaseQuantities"}


def placement_matrix(a, b):
    """Локальная ось Z — вдоль стержня (по ней выдавливается сечение), X — перпендикуляр в вертикальной плоскости."""
    a, b = np.array(a, float) * 1000, np.array(b, float) * 1000
    z = b - a
    z /= np.linalg.norm(z)
    ref = np.array([0.0, 0.0, 1.0]) if abs(z[2]) < 0.99 else np.array([1.0, 0.0, 0.0])
    x = np.cross(ref, z)
    x /= np.linalg.norm(x)
    y = np.cross(z, x)
    m = np.eye(4)
    m[:3, 0], m[:3, 1], m[:3, 2], m[:3, 3] = x, y, z, a
    return m


def write(path, spec, name):
    s, rods = structure.members(spec)
    run = ifcopenshell.api.run
    model = ifcopenshell.file(schema="IFC4")
    project = run("root.create_entity", model, ifc_class="IfcProject", name=name)
    run("unit.assign_unit", model, length={"is_metric": True, "raw": "MILLIMETERS"})
    model_ctx = run("context.add_context", model, context_type="Model")
    body = run("context.add_context", model, context_type="Model", context_identifier="Body", target_view="MODEL_VIEW", parent=model_ctx)
    site = run("root.create_entity", model, ifc_class="IfcSite", name="Участок")
    building = run("root.create_entity", model, ifc_class="IfcBuilding", name=name)
    storey = run("root.create_entity", model, ifc_class="IfcBuildingStorey", name="Навес")
    run("aggregate.assign_object", model, relating_object=project, products=[site])
    run("aggregate.assign_object", model, relating_object=site, products=[building])
    run("aggregate.assign_object", model, relating_object=building, products=[storey])
    steel = run("material.add_material", model, name="Сталь", category="steel")
    profiles = {}
    products = []
    for rod in rods:
        length = math.dist(rod["a"], rod["b"]) * 1000
        if length < 1:
            continue
        if rod["profile"] not in profiles:
            b, h, t = structure.profile_size(rod["profile"])
            profiles[rod["profile"]] = model.create_entity("IfcRectangleHollowProfileDef", ProfileType="AREA", ProfileName=rod["profile"],
                                                           XDim=b * 1000, YDim=h * 1000, WallThickness=t * 1000)
        element = run("root.create_entity", model, ifc_class=CLASSES[rod["role"]], name=f'{NAMES[rod["role"]]} {rod["profile"]}')
        shape = run("geometry.add_profile_representation", model, context=body, profile=profiles[rod["profile"]], depth=length / 1000)
        run("geometry.assign_representation", model, product=element, representation=shape)
        run("geometry.edit_object_placement", model, product=element, matrix=placement_matrix(rod["a"], rod["b"]), is_si=False)
        qto = run("pset.add_qto", model, product=element, name=QTOS[CLASSES[rod["role"]]])
        run("pset.edit_qto", model, qto=qto, properties={"Length": round(length, 1), "NetWeight": round(length / 1000 * structure.kg_per_m(rod["profile"]), 2)})
        products.append(element)
    run("spatial.assign_container", model, relating_structure=storey, products=products)
    run("material.assign_material", model, products=products, material=steel)
    model.write(path)
    return len(products)
