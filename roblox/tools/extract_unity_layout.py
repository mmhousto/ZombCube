#!/usr/bin/env python3
"""Extracts each level's gameplay markers from the Unity project into Luau modules.

Reads the level scenes (the Arena's GameScene also reads the Environment prefab it places) and
writes roblox/src/shared/Levels/<Name>Layout.luau with, in Unity world units:
  - PlayerSpawns: SP1..SP4
  - EnemySpawns:  every object tagged "SpawnPoint"
  - BossSpawns:   objects named "BossSpawnPoint*" (empty means "use EnemySpawns")
  - HealthPacks / Weapons: positions of the HealthPack and WeaponPickup prefab instances
  - Lights: point and spot lights, which an FBX export of the level drops
  - Anchors: centres of uniquely named meshes, to line the FBX import up with the markers
  - Boxes: plain box meshes with their material, which the game rebuilds as Parts

Run from the repository root:  python3 roblox/tools/extract_unity_layout.py
Only the standard library is used; the Unity YAML is parsed with regular expressions.
"""
import math
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ASSETS = os.path.join(ROOT, "Assets")
LEVELS_OUT = os.path.join(ROOT, "roblox", "src", "shared", "Levels")
# name -> (scene, extra prefab placed at the origin with no rotation, or None)
LEVELS = {
    "Arena": ("Scenes/GameScene.unity", "Prefabs/Maps/Environment.prefab"),
    "Spaceship": ("Scenes/Levels/Spaceship/SpaceshipScene.unity", None),
    "Theatre": ("Scenes/Levels/MovieTheatre/MovieTheatreScene.unity", None),
}

PICKUP_PREFABS = {
    "HealthPack.prefab": "HealthPack",
    "WeaponPickup.prefab": "SMB",
    "WeaponPickup AB.prefab": "AB",
    "WeaponPickup Shotblaster.prefab": "Shotblaster",
    "WeaponPickup Sniper Blaster.prefab": "Sniper",
}


def load_docs(path):
    text = open(path, encoding="utf-8").read()
    parts = re.split(r"\n--- !u!(\d+) &(-?\d+)[^\n]*\n", text)
    docs = {}
    for i in range(1, len(parts), 3):
        docs[parts[i + 1]] = (parts[i], parts[i + 2])
    return docs


def field(body, key):
    m = re.search(r"(?:^|\n)\s*" + re.escape(key) + r": (.*)", body)
    return m.group(1) if m else None


def nums(s):
    return [float(x) for x in re.findall(r"[xyzw]: (-?[\d.]+(?:e-?\d+)?)", s or "")]


def qmul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def qrot(q, v):
    x, y, z, w = q
    p = (v[0], v[1], v[2], 0.0)
    r = qmul(qmul(q, p), (-x, -y, -z, w))
    return (r[0], r[1], r[2])


class Hierarchy:
    """Transforms of one scene or prefab file, resolved to world positions."""

    def __init__(self, docs):
        self.docs = docs
        self.renderers = {}
        for k, (t, b) in docs.items():
            if t == "23":
                m = re.search(r"m_GameObject: \{fileID: (-?\d+)\}", b)
                if m:
                    self.renderers.setdefault(m.group(1), []).append((k, (t, b)))
        self.go = {k: b for k, (t, b) in docs.items() if t == "1"}
        # MaterialForLevel picks a renderer's material by texture pack; the Roblox port always uses
        # the Sci-Fi pack, the second element of materialsForLevel.
        self.level_material = {}
        for k, (t, b) in docs.items():
            if t == "114" and MATERIAL_FOR_LEVEL in b and "materialsForLevel:" in b:
                section = re.split(r"\n  [A-Za-z_]", b.split("materialsForLevel:", 1)[1], maxsplit=1)[0]
                guids = re.findall(r"guid: ([0-9a-f]+)", section)
                m = re.search(r"m_GameObject: \{fileID: (-?\d+)\}", b)
                if m and len(guids) > SCIFI_PACK:
                    self.level_material[m.group(1)] = material_names().get(guids[SCIFI_PACK], "")
        self.tr = {}
        self.tr_of_go = {}
        for k, (t, b) in docs.items():
            if t in ("4", "224"):
                self.tr[k] = b
                m = re.search(r"m_GameObject: \{fileID: (-?\d+)\}", b)
                if m:
                    self.tr_of_go[m.group(1)] = k

    def local(self, tid):
        b = self.tr[tid]
        pos = nums(field(b, "m_LocalPosition")) or [0, 0, 0]
        rot = nums(field(b, "m_LocalRotation")) or [0, 0, 0, 1]
        scl = nums(field(b, "m_LocalScale")) or [1, 1, 1]
        parent = re.search(r"m_Father: \{fileID: (-?\d+)", b).group(1)
        return pos, rot, scl, parent

    def world(self, tid):
        pos, rot, scl, parent = self.local(tid)
        p = tuple(pos)
        while parent != "0" and parent in self.tr:
            ppos, prot, pscl, parent = self.local(parent)
            scaled = (p[0] * pscl[0], p[1] * pscl[1], p[2] * pscl[2])
            r = qrot(tuple(prot), scaled)
            p = (r[0] + ppos[0], r[1] + ppos[1], r[2] + ppos[2])
        return p

    def world_point(self, tid, point):
        """A point in a transform's local space, in world space."""
        p = tuple(point)
        while tid != "0" and tid in self.tr:
            pos, rot, scl, parent = self.local(tid)
            scaled = (p[0] * scl[0], p[1] * scl[1], p[2] * scl[2])
            r = qrot(tuple(rot), scaled)
            p = (r[0] + pos[0], r[1] + pos[1], r[2] + pos[2])
            tid = parent
        return p

    def boxes(self):
        """Meshes that are plain axis-aligned boxes in world space (every vertex on a corner of
        their bounding box), as (centre, size). The game rebuilds these as Parts."""
        return [(c, z, m, builtin) for c, z, m, builtin, box in self.mesh_bounds() if box]

    def other_meshes(self):
        """Meshes that aren't plain boxes, with a material, as (centre, size, material). The game
        colours the imported MeshPart at that centre (imports lose their colours)."""
        return [(c, z, m) for c, z, m, _, box in self.mesh_bounds() if not box and m]

    def stairs(self):
        """ProBuilder stairs (meshes named "Stairs...") as (centre, size, down): `down` is the
        horizontal unit direction toward the bottom step. The game covers each with an invisible
        ramp, as the imported mesh's collision isn't stepped."""
        out = []
        for name, verts, tid, _ in self.meshes():
            if not name.startswith("Stairs"):
                continue
            pts = [self.world_point(tid, v) for v in verts]
            lo = [min(q[i] for q in pts) for i in range(3)]
            hi = [max(q[i] for q in pts) for i in range(3)]
            levels = sorted({round(q[1], 3) for q in pts})
            if len(levels) < 3:
                continue

            def centre_at(y):
                sel = [q for q in pts if abs(q[1] - y) < 1e-3]
                return [sum(q[i] for q in sel) / len(sel) for i in range(3)]
            first, top = centre_at(levels[1]), centre_at(levels[-1])
            dx, dz = first[0] - top[0], first[2] - top[2]
            down = (1 if dx > 0 else -1, 0, 0) if abs(dx) >= abs(dz) else (0, 0, 1 if dz > 0 else -1)
            out.append((tuple((lo[i] + hi[i]) / 2 for i in range(3)), tuple(hi[i] - lo[i] for i in range(3)), down))
        return out

    def mesh_bounds(self):
        """(centre, size, material, built-in cube, is a plain box) of every mesh's world bounds."""
        out = []
        for _, verts, tid, material, builtin in self.meshes(with_kind=True):
            pts = [self.world_point(tid, v) for v in verts]
            lo = [min(q[i] for q in pts) for i in range(3)]
            hi = [max(q[i] for q in pts) for i in range(3)]
            eps = 1e-3 * max(1.0, max(hi[i] - lo[i] for i in range(3)))
            box = all(min(abs(q[i] - lo[i]), abs(q[i] - hi[i])) < eps for q in pts for i in range(3)) \
                and min(hi[i] - lo[i] for i in range(3)) > eps
            out.append((tuple((lo[i] + hi[i]) / 2 for i in range(3)), tuple(hi[i] - lo[i] for i in range(3)), material, builtin, box))
        return out

    def meshes(self, with_kind=False):
        """(name, local vertices, transform id) for ProBuilder meshes and built-in cubes."""
        cube = [(x, y, z) for x in (-0.5, 0.5) for y in (-0.5, 0.5) for z in (-0.5, 0.5)]
        for _, (t, body) in self.docs.items():
            gid = re.search(r"m_GameObject: \{fileID: (-?\d+)\}", body)
            if not gid or gid.group(1) not in self.tr_of_go:
                continue
            if (field(self.go[gid.group(1)], "m_IsActive") or "1").strip() == "0":
                continue
            builtin = False
            if t == "114" and "m_Positions:" in body:
                section = body.split("m_Positions:", 1)[1].split("\n  m_", 1)[0]
                verts = [tuple(float(v) for v in m) for m in re.findall(
                    r"- \{x: (-?[\d.e-]+), y: (-?[\d.e-]+), z: (-?[\d.e-]+)\}", section)]
            elif t == "33" and "fileID: 10202, guid: 0000000000000000e000000000000000" in body:
                verts = cube
                builtin = True
            else:
                continue
            if verts:
                entry = (field(self.go[gid.group(1)], "m_Name") or "", verts, self.tr_of_go[gid.group(1)],
                         self.material_of(gid.group(1)))
                yield entry + (builtin,) if with_kind else entry

    def material_of(self, gid):
        """Name of the material a GameObject renders with (its MaterialForLevel Sci-Fi material, else
        the first on its MeshRenderer), or ""."""
        if self.level_material.get(gid):
            return self.level_material[gid]
        for _, (t, body) in self.renderers.get(gid, []):
            m = re.search(r"m_Materials:\n\s+- \{fileID: \d+, guid: ([0-9a-f]+)", body)
            if m:
                return material_names().get(m.group(1), "")
        return ""

    def mesh_centres(self):
        """name -> world centres of the axis-aligned boxes around its meshes (where an FBX export
        places each MeshPart)."""
        out = {}
        for name, verts, tid, _ in self.meshes():
            pts = [self.world_point(tid, v) for v in verts]
            centre = tuple((min(q[i] for q in pts) + max(q[i] for q in pts)) / 2 for i in range(3))
            out.setdefault(name, []).append(centre)
        return out

    def lights(self):
        """Point and spot lights (Light components) as (position, (r, g, b), range, intensity)."""
        for lid, (t, body) in self.docs.items():
            if t != "108":
                continue
            kind = int(field(body, "m_Type") or 2)
            gid = re.search(r"m_GameObject: \{fileID: (-?\d+)\}", body).group(1)
            tid = self.tr_of_go.get(gid)
            if kind not in (0, 2) or not tid or (field(body, "m_Enabled") or "1").strip() == "0":
                continue
            c = re.search(r"m_Color: \{r: (-?[\d.e-]+), g: (-?[\d.e-]+), b: (-?[\d.e-]+)", body)
            color = tuple(float(x) for x in c.groups()) if c else (1.0, 1.0, 1.0)
            yield self.world(tid), color, float(field(body, "m_Range") or 10), float(field(body, "m_Intensity") or 1)

    def objects(self):
        for gid, body in self.go.items():
            tid = self.tr_of_go.get(gid)
            if tid:
                yield field(body, "m_Name") or "", field(body, "m_TagString") or "", self.world(tid)


MATERIAL_FOR_LEVEL = "guid: 1a56650a844c382408c5c69e43abccf2"  # Assets/Scripts/MaterialForLevel.cs
SCIFI_PACK = 1  # index into materialsForLevel

_MATERIALS = None
_TEXTURES = None


def texture_names():
    """guid -> texture file name without extension, for every image in the project."""
    global _TEXTURES
    if _TEXTURES is None:
        _TEXTURES = {}
        for dirpath, _, files in os.walk(ASSETS):
            for f in files:
                if re.search(r"\.(png|psd|jpg|jpeg|tga|tif)\.meta$", f, re.I):
                    m = re.search(r"guid: ([0-9a-f]+)", open(os.path.join(dirpath, f), encoding="utf-8").read())
                    if m:
                        _TEXTURES[m.group(1)] = os.path.splitext(f[:-len(".meta")])[0]
    return _TEXTURES


def material_info(name):
    """(base texture name or "", (r, g, b), (tiling u, v)) of a material."""
    for dirpath, _, files in os.walk(ASSETS):
        if name + ".mat" in files and "Photon" not in dirpath:
            text = open(os.path.join(dirpath, name + ".mat"), encoding="utf-8").read()
            tex, tiling = "", (1.0, 1.0)
            m = re.search(r"- _BaseMap:\n\s+m_Texture: \{fileID: \d+(?:, guid: ([0-9a-f]+))?.*\n\s+m_Scale: \{x: ([\d.e-]+), y: ([\d.e-]+)\}", text) or \
                re.search(r"- _MainTex:\n\s+m_Texture: \{fileID: \d+(?:, guid: ([0-9a-f]+))?.*\n\s+m_Scale: \{x: ([\d.e-]+), y: ([\d.e-]+)\}", text)
            if m:
                tex = texture_names().get(m.group(1) or "", "")
                tiling = (float(m.group(2)), float(m.group(3)))
            c = material_colour(name)
            return tex, c[:3], tiling
    return "", (1.0, 1.0, 1.0), (1.0, 1.0)


def material_names():
    """guid -> material name, for every .mat in the project."""
    global _MATERIALS
    if _MATERIALS is None:
        _MATERIALS = {}
        for dirpath, _, files in os.walk(ASSETS):
            for f in files:
                if f.endswith(".mat.meta"):
                    m = re.search(r"guid: ([0-9a-f]+)", open(os.path.join(dirpath, f), encoding="utf-8").read())
                    if m:
                        _MATERIALS[m.group(1)] = f[:-len(".mat.meta")]
    return _MATERIALS


def guid_of(path):
    meta = open(path + ".meta", encoding="utf-8").read()
    return re.search(r"guid: ([0-9a-f]+)", meta).group(1)


def prefab_instances(scene_text, guid):
    """Root positions and yaws (degrees about Y) of the scene's instances of one prefab (parented
    at the scene root)."""
    out = []
    for block in re.split(r"\n--- ", scene_text):
        if not block.startswith("!u!1001 ") or ("m_SourcePrefab: {fileID: 100100000, guid: " + guid) not in block:
            continue
        pos = {}
        for m in re.finditer(r"propertyPath: m_LocalPosition\.([xyz])\n\s+value: (-?[\d.e-]+)", block):
            pos.setdefault(m.group(1), float(m.group(2)))
        rot = {}
        for m in re.finditer(r"propertyPath: m_LocalRotation\.([xyzw])\n\s+value: (-?[\d.e-]+)", block):
            rot.setdefault(m.group(1), float(m.group(2)))
        # Pickups only turn about Y: yaw from the quaternion's y and w.
        yaw = math.degrees(2 * math.atan2(rot.get("y", 0.0), rot.get("w", 1.0))) % 360
        yaw = round(yaw, 1) % 360
        out.append(((pos.get("x", 0.0), pos.get("y", 0.0), pos.get("z", 0.0)), yaw))
    return out


def num(x):
    return ("%.3f" % x).rstrip("0").rstrip(".")


def fmt(v):
    return "{ %s, %s, %s }" % tuple(("%.3f" % c).rstrip("0").rstrip(".") for c in v)


def pick_anchors(centres, count=24):
    """Up to `count` uniquely named meshes, spread across the level (farthest-point sampling)."""
    pool = sorted((n, v[0]) for n, v in centres.items()
                  if len(v) == 1 and n and re.fullmatch(r"[A-Za-z0-9 _-]+", n))
    if not pool:
        return []
    cx = [sum(p[i] for _, p in pool) / len(pool) for i in range(3)]
    chosen = [max(pool, key=lambda e: math.dist(e[1], cx))]
    while len(chosen) < min(count, len(pool)):
        chosen.append(max((e for e in pool if e not in chosen),
                          key=lambda e: min(math.dist(e[1], c[1]) for c in chosen)))
    return sorted(chosen)


def extract(name, scene_rel, prefab_rel):
    scene_path = os.path.join(ASSETS, scene_rel)
    hierarchies = [Hierarchy(load_docs(scene_path))]
    if prefab_rel:
        hierarchies.append(Hierarchy(load_docs(os.path.join(ASSETS, prefab_rel))))

    players = {}
    enemies, bosses = [], []
    for h in hierarchies:
        for obj_name, tag, pos in h.objects():
            if re.fullmatch(r"SP[1-4]", obj_name):
                players[obj_name] = pos
            elif tag == "SpawnPoint":
                enemies.append(pos)
            elif obj_name.startswith("BossSpawnPoint"):
                bosses.append(pos)

    scene_text = open(scene_path, encoding="utf-8").read()
    health, weapons = [], []
    for prefab, kind in PICKUP_PREFABS.items():
        for pos, yaw in prefab_instances(scene_text, guid_of(os.path.join(ASSETS, "Prefabs", prefab))):
            (health if kind == "HealthPack" else weapons).append((kind, pos, yaw))

    lights = []
    centres = {}
    for h in hierarchies:
        lights.extend(h.lights())
        for n, v in h.mesh_centres().items():
            centres.setdefault(n, []).extend(v)
    anchors = pick_anchors(centres)
    boxes = []
    for h in hierarchies:
        boxes.extend(h.boxes())
    boxes.sort()
    meshes = []
    for h in hierarchies:
        meshes.extend(h.other_meshes())
    meshes.sort()
    stairs = []
    for h in hierarchies:
        stairs.extend(h.stairs())
    stairs.sort()
    used = sorted({m for _, _, m, _ in boxes if m} | {m for _, _, m in meshes})
    lights.sort()

    enemies.sort()
    bosses.sort()
    sources = "Assets/" + scene_rel + (" and Assets/" + prefab_rel if prefab_rel else "")
    lines = [
        "--!strict",
        "-- GENERATED by roblox/tools/extract_unity_layout.py from " + sources + ".",
        "-- Unity world units; do not edit by hand.",
        "return {",
        "\tPlayerSpawns = {",
    ]
    lines += ["\t\t%s, -- %s" % (fmt(players[k]), k) for k in sorted(players)]
    lines += ["\t},", "\tEnemySpawns = {"]
    lines += ["\t\t%s," % fmt(p) for p in enemies]
    lines += ["\t},", "\tBossSpawns = {"]
    lines += ["\t\t%s," % fmt(p) for p in bosses]
    lines += ["\t},", "\t-- { x, y, z, Unity yaw in degrees }", "\tHealthPacks = {"]
    lines += ["\t\t%s, %s }," % (fmt(p)[:-2], num(y)) for _, p, y in health]
    lines += ["\t},", "\tWeapons = {"]
    lines += ["\t\t{ Weapon = \"%s\", Position = %s, Yaw = %s }," % (k, fmt(p), num(y)) for k, p, y in weapons]
    lines += ["\t},", "\t-- Point and spot lights {position, colour 0-1, range, intensity}: FBX export drops them.", "\tLights = {"]
    lines += ["\t\t{ Position = %s, Color = %s, Range = %s, Intensity = %s }," % (fmt(p), fmt(c), num(r), num(i)) for p, c, r, i in lights]
    lines += ["\t},", "\t-- Centres of uniquely named meshes, used to line up the FBX import (Levels/Imported.luau).", "\tAnchors = {"]
    lines += ["\t\t{ Name = \"%s\", Position = %s }," % (n, fmt(p)) for n, p in anchors]
    lines += ["\t},", "\t-- Plain box meshes {centre, size, Unity material, built-in cube (UVs 0-1 per face)}: rebuilt", "\t-- as Parts when the level loads.", "\tBoxes = {"]
    lines += ["\t\t{ %s, %s, \"%s\"%s }," % (fmt(c), fmt(z), m, ", true" if b else "") for c, z, m, b in boxes]
    lines += ["\t},", "\t-- Other meshes {centre, size, Unity material}: the imported MeshPart there is coloured.", "\tMeshes = {"]
    lines += ["\t\t{ %s, %s, \"%s\" }," % (fmt(c), fmt(z), m) for c, z, m in meshes]
    lines += ["\t},", "\t-- Stairs {centre, size, direction down the steps}: covered by an invisible ramp to walk on.", "\tStairs = {"]
    lines += ["\t\t{ %s, %s, %s }," % (fmt(c), fmt(z), fmt(d)) for c, z, d in stairs]
    lines += ["\t},", "\t-- Unity materials {base texture, colour 0-1, tiling}.", "\tMaterials = {"]
    for m in used:
        tex, col, tiling = material_info(m)
        lines.append("\t\t[\"%s\"] = { Texture = \"%s\", Color = %s, Tiling = { %s, %s } }," % (m, tex, fmt(col), num(tiling[0]), num(tiling[1])))
    lines += ["\t},", "}", ""]
    out = os.path.join(LEVELS_OUT, name + "Layout.luau")
    open(out, "w", encoding="utf-8").write("\n".join(lines))
    print("%s: players %d, enemy spawns %d, boss spawns %d, health packs %d, weapons %d, lights %d, anchors %d, boxes %d -> %s"
          % (name, len(players), len(enemies), len(bosses), len(health), len(weapons), len(lights), len(anchors), len(boxes), os.path.relpath(out, ROOT)))


# Prefabs whose part materials the game needs (imports lose their colours), by model name.
LOOKS = {
    "Pistol": "Prefabs/Gun Prefab/HK VP9 9mm Pistol.prefab",
    "SMB": "Prefabs/Gun Prefab/Submachine Blaster.prefab",
    "AB": "Prefabs/Gun Prefab/AB.prefab",
    "Shotblaster": "Prefabs/Gun Prefab/Shotblaster.prefab",
    "Sniper": "Prefabs/Gun Prefab/Sniper.prefab",
    "GrenadePowerUp": "Prefabs/Powerups/GrenadePowerUp.prefab",
    "Grenade": "Prefabs/Grenade.prefab",
}
# Parts whose Unity mesh has several materials but came in as one MeshPart: the material to show.
# The thrown grenade's body is GernadeBlack and GernadeGreen submeshes; it reads as green.
LOOK_OVERRIDES = {"Grenade": {"Grenade": "GernadeGreen"}}
# The TripleShot / FullyAuto power-ups are the pistol with glowing projectiles in front of it.
EXTRA_MATERIALS = ["ProjectilePowerup"]


def material_colour(name):
    """(r, g, b, a, glows) of a material's base colour; glows when it has emission."""
    for dirpath, _, files in os.walk(ASSETS):
        if name + ".mat" in files and "Photon" not in dirpath:
            text = open(os.path.join(dirpath, name + ".mat"), encoding="utf-8").read()
            m = re.search(r"- _BaseColor: \{r: ([\d.e-]+), g: ([\d.e-]+), b: ([\d.e-]+), a: ([\d.e-]+)", text) or \
                re.search(r"- _Color: \{r: ([\d.e-]+), g: ([\d.e-]+), b: ([\d.e-]+), a: ([\d.e-]+)", text)
            e = re.search(r"- _EmissionColor: \{r: ([\d.e-]+), g: ([\d.e-]+), b: ([\d.e-]+)", text)
            glows = bool(e) and max(float(x) for x in e.groups()) > 0 and "_EMISSION" in text
            if m:
                return tuple(float(x) for x in m.groups()) + (glows,)
    return (1.0, 1.0, 1.0, 1.0, False)


# Blasters whose dropped parts are rebuilt from Boxes. Only the pistol is missing any, and only its
# import shares the prefab's origin (the others were exported in place, far off it).
BLASTERS = ["Pistol"]


def box_edges(pts):
    """The three edges of a box (any rotation) from one of its 8 corners, or None if it isn't one:
    three mutually perpendicular vectors to other corners that add up to the opposite corner."""
    o = pts[0]
    vs = [tuple(q[i] - o[i] for i in range(3)) for q in pts[1:]]
    dot = lambda a, b: sum(a[i] * b[i] for i in range(3))
    size = max(dot(v, v) for v in vs) ** 0.5
    if size == 0:
        return None
    for a in range(7):
        for b in range(a + 1, 7):
            for c in range(b + 1, 7):
                e = (vs[a], vs[b], vs[c])
                if min(dot(v, v) for v in e) < (1e-4 * size) ** 2:
                    continue
                if max(abs(dot(e[0], e[1])), abs(dot(e[0], e[2])), abs(dot(e[1], e[2]))) > 1e-4 * size * size:
                    continue
                far = tuple(e[0][i] + e[1][i] + e[2][i] for i in range(3))
                if any(all(abs(far[i] - v[i]) < 1e-3 * size for i in range(3)) for v in vs):
                    return e
    return None


def extract_blasters():
    """Writes BlasterLook.luau: which material each blaster part has (the import loses colours)."""
    used = set(EXTRA_MATERIALS)
    lines = [
        "--!strict",
        "-- GENERATED by roblox/tools/extract_unity_layout.py from the blaster and power-up prefabs.",
        "-- The material of each part of each model, by Unity part name (the importer adds \"_1\" to repeats).",
        "-- DefaultBlaster parts take the player's blaster cosmetic. Do not edit by hand.",
        "return {",
        "\tParts = {",
    ]
    for weapon, prefab in LOOKS.items():
        h = Hierarchy(load_docs(os.path.join(ASSETS, prefab)))
        by_name = {}
        for gid, body in h.go.items():
            mat = h.material_of(gid)
            if mat:
                by_name.setdefault(field(body, "m_Name") or "", []).append(mat)
        lines.append("\t\t%s = {" % weapon)
        for name in sorted(by_name):
            mats = by_name[name]
            mat = max(sorted(set(mats)), key=lambda m: (mats.count(m), m == "DefaultBlaster"))  # ties: the tintable one
            mat = LOOK_OVERRIDES.get(weapon, {}).get(name, mat)
            used.add(mat)
            lines.append("\t\t\t[\"%s\"] = \"%s\"," % (name, mat))
        lines.append("\t\t},")
    lines += [
        "\t},",
        "\t-- Box-shaped parts of each blaster, so ones the 3D importer dropped (the pistol's Hand Guard,",
        "\t-- Trigger and Trigger Guards) can be built as Parts: { name, material, centre, edge1, edge2, edge3 }",
        "\t-- in the import's space (100 studs per Unity unit, Z flipped), the edges full length.",
        "\tBoxes = {",
    ]
    for weapon in BLASTERS:
        h = Hierarchy(load_docs(os.path.join(ASSETS, LOOKS[weapon])))
        lines.append("\t\t%s = {" % weapon)
        for name, verts, tid, mat in h.meshes():
            if len(verts) != 8:
                continue
            pts = [h.world_point(tid, v) for v in verts]
            edges = box_edges(pts)
            if not edges:
                continue
            to_import = lambda v: (v[0] * 100, v[1] * 100, -v[2] * 100)
            centre = to_import(tuple(sum(q[i] for q in pts) / 8 for i in range(3)))
            mat = LOOK_OVERRIDES.get(weapon, {}).get(name, mat) or "DefaultBlaster"
            used.add(mat)
            vec = lambda v: "{ %s }" % ", ".join(num(round(x, 4)) for x in v)
            lines.append("\t\t\t{ \"%s\", \"%s\", %s, %s, %s, %s }," % (
                name, mat, vec(centre), vec(to_import(edges[0])), vec(to_import(edges[1])), vec(to_import(edges[2]))))
        lines.append("\t\t},")
    lines += ["\t},", "\t-- Material colours {r, g, b, alpha, glows}.", "\tMaterials = {"]
    for mat in sorted(used):
        c = material_colour(mat)
        lines.append("\t\t[\"%s\"] = { %s, %s }," % (mat, ", ".join(num(x) for x in c[:4]), "true" if c[4] else "false"))
    lines += ["\t},", "}", ""]
    out = os.path.join(ROOT, "roblox", "src", "shared", "BlasterLook.luau")
    open(out, "w", encoding="utf-8").write("\n".join(lines))
    print("looks: %d -> %s" % (len(LOOKS), os.path.relpath(out, ROOT)))


def main():
    for name, (scene_rel, prefab_rel) in LEVELS.items():
        extract(name, scene_rel, prefab_rel)
    extract_blasters()


if __name__ == "__main__":
    sys.exit(main())
