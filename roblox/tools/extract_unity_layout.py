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


# ---------------------------------------------------------------------------------------------
# Blaster animations: each blaster's Animator clips, baked for the Roblox viewmodel.

ANIM_DIR = os.path.join(ASSETS, "Prefabs", "Gun Prefab", "Animations")
ANIM_FPS = 30


def _m_trs(p, q, s):
    """3x4 affine matrix (rows) of translate * rotate * scale."""
    x, y, z, w = q
    r = [
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ]
    return [[r[i][0] * s[0], r[i][1] * s[1], r[i][2] * s[2], p[i]] for i in range(3)]


def _m_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) + (a[i][3] if j == 3 else 0) for j in range(4)] for i in range(3)]


def _m_inv(m):
    a = [row[:3] for row in m]
    det = (a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
           + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0]))
    inv = [[(a[(j + 1) % 3][(i + 1) % 3] * a[(j + 2) % 3][(i + 2) % 3] - a[(j + 1) % 3][(i + 2) % 3] * a[(j + 2) % 3][(i + 1) % 3]) / det
            for j in range(3)] for i in range(3)]
    t = [-sum(inv[i][k] * m[k][3] for k in range(3)) for i in range(3)]
    return [inv[i] + [t[i]] for i in range(3)]


def _m_quat(m):
    """Rotation of a 3x4 matrix as a quaternion (columns normalised and made orthogonal first)."""
    cols = [[m[r][c] for r in range(3)] for c in range(3)]
    dot = lambda u, v: sum(u[i] * v[i] for i in range(3))
    unit = lambda u: [x / dot(u, u) ** 0.5 for x in u]
    c0 = unit(cols[0])
    c1 = unit([cols[1][i] - dot(cols[1], c0) * c0[i] for i in range(3)])
    c2 = [c0[1] * c1[2] - c0[2] * c1[1], c0[2] * c1[0] - c0[0] * c1[2], c0[0] * c1[1] - c0[1] * c1[0]]
    r = [[c0[i], c1[i], c2[i]] for i in range(3)]
    tr = r[0][0] + r[1][1] + r[2][2]
    if tr > 0:
        k = 0.5 / (tr + 1) ** 0.5
        q = ((r[2][1] - r[1][2]) * k, (r[0][2] - r[2][0]) * k, (r[1][0] - r[0][1]) * k, 0.25 / k)
    elif r[0][0] > r[1][1] and r[0][0] > r[2][2]:
        k = 2 * (1 + r[0][0] - r[1][1] - r[2][2]) ** 0.5
        q = (0.25 * k, (r[0][1] + r[1][0]) / k, (r[0][2] + r[2][0]) / k, (r[2][1] - r[1][2]) / k)
    elif r[1][1] > r[2][2]:
        k = 2 * (1 + r[1][1] - r[0][0] - r[2][2]) ** 0.5
        q = ((r[0][1] + r[1][0]) / k, 0.25 * k, (r[1][2] + r[2][1]) / k, (r[0][2] - r[2][0]) / k)
    else:
        k = 2 * (1 + r[2][2] - r[0][0] - r[1][1]) ** 0.5
        q = ((r[0][2] + r[2][0]) / k, (r[1][2] + r[2][1]) / k, 0.25 * k, (r[1][0] - r[0][1]) / k)
    return q if q[3] >= 0 else tuple(-x for x in q)


def _euler_quat(e):
    """Unity Euler angles (degrees, applied Z, then X, then Y) as a quaternion."""
    half = [math.radians(a) / 2 for a in e]
    qx = (math.sin(half[0]), 0.0, 0.0, math.cos(half[0]))
    qy = (0.0, math.sin(half[1]), 0.0, math.cos(half[1]))
    qz = (0.0, 0.0, math.sin(half[2]), math.cos(half[2]))
    return qmul(qmul(qy, qx), qz)


def _key_value(s):
    s = s.strip()
    if s.startswith("{"):
        return tuple(float(x) for x in re.findall(r"[xyz]: (-?(?:Infinity|[\d.]+(?:e[-+]?\d+)?))", s))
    return float(s)


def load_clip(name):
    """{(kind, path): keys} of a clip ('pos' / 'euler' vector curves, 'active' m_IsActive), its
    length and whether it loops. keys: [(time, value, inSlope, outSlope)]."""
    text = open(os.path.join(ANIM_DIR, name + ".anim"), encoding="utf-8").read()
    curves = {}
    for section, kind in (("m_EulerCurves", "euler"), ("m_PositionCurves", "pos"), ("m_FloatCurves", "active")):
        m = re.search(r"\n  %s:(.*?)\n  m_[A-Za-z]+:" % section, text, re.S)
        for c in re.split(r"\n  - ", m.group(1))[1:] if m else []:
            attr = re.search(r"\n    attribute: (.*)", c)
            if kind == "active" and (not attr or attr.group(1).strip() != "m_IsActive"):
                continue
            path = re.search(r"\n    path: ?(.*)", c).group(1).strip()
            keys = [(float(t), _key_value(v), _key_value(i), _key_value(o)) for t, v, i, o in re.findall(
                r"time: ([\d.e-]+)\n\s+value: (.*)\n\s+inSlope: (.*)\n\s+outSlope: (.*)", c)]
            if keys:
                curves[(kind, path)] = keys
    length = float(field(text, "m_StopTime") or 0) - float(field(text, "m_StartTime") or 0)
    loop = (field(text, "m_LoopTime") or "0").strip() == "1"
    return curves, length, loop


def _hermite(keys, t):
    """A Unity curve at time t (clamped at both ends), per component."""
    if t <= keys[0][0]:
        return keys[0][1]
    if t >= keys[-1][0]:
        return keys[-1][1]
    for (t0, v0, _, o0), (t1, v1, i1, _) in zip(keys, keys[1:]):
        if t0 <= t <= t1:
            dt = t1 - t0
            u = (t - t0) / dt if dt > 0 else 0
            h00, h10, h01, h11 = 2 * u ** 3 - 3 * u ** 2 + 1, u ** 3 - 2 * u ** 2 + u, -2 * u ** 3 + 3 * u ** 2, u ** 3 - u ** 2

            def one(a, b, ma, mb):
                if math.isinf(ma) or math.isinf(mb):
                    return a  # a stepped key
                return h00 * a + h10 * dt * ma + h01 * b + h11 * dt * mb
            if isinstance(v0, tuple):
                return tuple(one(v0[i], v1[i], o0[i], i1[i]) for i in range(len(v0)))
            return one(v0, v1, o0, i1)
    return keys[-1][1]


def load_controller(guid):
    """The Animator controller with this guid: (states [(name, clip)], default state index,
    transitions [(from index or 0 for any state, to, trigger or None, exit time or None,
    duration, duration in seconds?)])."""
    for f in os.listdir(ANIM_DIR):
        if f.endswith(".controller.meta") and guid in open(os.path.join(ANIM_DIR, f), encoding="utf-8").read():
            path = os.path.join(ANIM_DIR, f[:-5])
            break
    else:
        return None
    docs = load_docs(path)
    clip_of_guid = {}
    for f in os.listdir(ANIM_DIR):
        if f.endswith(".anim.meta"):
            g = re.search(r"guid: (\w+)", open(os.path.join(ANIM_DIR, f), encoding="utf-8").read()).group(1)
            clip_of_guid[g] = f[:-len(".anim.meta")]
    ids = sorted(k for k, (t, _) in docs.items() if t == "1102")
    index = {k: i + 1 for i, k in enumerate(ids)}
    states = []
    for k in ids:
        b = docs[k][1]
        m = re.search(r"m_Motion: \{fileID: \d+, guid: (\w+)", b)
        states.append(((field(b, "m_Name") or "").strip(), clip_of_guid.get(m.group(1)) if m else None))

    def transition(src, tid):
        b = docs[tid][1]
        dst = re.search(r"m_DstState: \{fileID: (-?\d+)", b).group(1)
        if dst not in index:
            return None
        conds = re.findall(r"m_ConditionMode: (\d+)\n\s+m_ConditionEvent: (\w+)", b)
        trigger = conds[0][1] if conds else None
        exit_time = float(field(b, "m_ExitTime")) if (field(b, "m_HasExitTime") or "0").strip() == "1" else None
        return (src, index[dst], trigger, exit_time, float(field(b, "m_TransitionDuration") or 0),
                (field(b, "m_HasFixedDuration") or "1").strip() == "1")
    transitions = []
    for k in ids:
        section = docs[k][1].split("m_Transitions:", 1)[1].split("m_StateMachineBehaviours", 1)[0]
        transitions += [transition(index[k], t) for t in re.findall(r"- \{fileID: (-?\d+)\}", section)]
    default = 1
    for k, (t, b) in docs.items():
        if t == "1107":
            d = re.search(r"m_DefaultState: \{fileID: (-?\d+)", b)
            default = index.get(d.group(1), 1) if d else 1
            section = b.split("m_AnyStateTransitions:", 1)[1].split("m_EntryTransitions", 1)[0]
            transitions += [transition(0, t) for t in re.findall(r"- \{fileID: (-?\d+)\}", section)]
    return states, default, [t for t in transitions if t]


class _AnimPose(Hierarchy):
    """A prefab's hierarchy with the Animator's own transform at the origin (Unity's clips key it
    there, and the imports were exported that way) and with clip values overriding the rest pose."""

    def __init__(self, docs, root_tid):
        super().__init__(docs)
        self.root_tid = root_tid
        self.override = {}  # tid -> (pos or None, rot or None)
        self.children = {}
        for tid, body in self.tr.items():
            father = re.search(r"m_Father: \{fileID: (-?\d+)", body)
            if father:  # stripped transforms (of nested prefabs) have none
                self.children.setdefault(father.group(1), []).append(tid)

    def local(self, tid):
        pos, rot, scl, parent = Hierarchy.local(self, tid)
        if tid == self.root_tid:
            pos, rot = [0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0]
        o = self.override.get(tid)
        if o:
            pos = list(o[0]) if o[0] is not None else pos
            rot = list(o[1]) if o[1] is not None else rot
        return pos, rot, scl, parent

    def matrix(self, tid):
        m = None
        while tid != "0" and tid in self.tr:
            pos, rot, scl, parent = self.local(tid)
            local = _m_trs(pos, rot, scl)
            m = local if m is None else _m_mul(local, m)
            tid = parent
        return m

    def name(self, tid):
        g = re.search(r"m_GameObject: \{fileID: (-?\d+)\}", self.tr[tid]).group(1)
        return (field(self.go[g], "m_Name") or "").strip()

    def find(self, path):
        tid = self.root_tid
        for part in [p for p in path.split("/") if p]:
            tid = next((c for c in self.children.get(tid, []) if self.name(c) == part), None)
            if tid is None:
                return None
        return tid


def _to_import(m):
    """A Unity-space 3x4 transform in import space (100 studs per unit, Z flipped)."""
    f = [1, 1, -1]
    return [[f[i] * m[i][j] * f[j] for j in range(3)] + [100 * f[i] * m[i][3]] for i in range(3)]


def extract_blaster_anims():
    """Writes BlasterAnims.luau: each blaster's Animator state machine and its clips, sampled as the
    movement of each animated node relative to the rest pose, in the import's space."""
    lines = [
        "--!strict",
        "-- GENERATED by roblox/tools/extract_unity_layout.py from the blaster prefabs' Animators",
        "-- (Assets/Prefabs/Gun Prefab/Animations). Do not edit by hand.",
        "--   Nodes: animated transforms (paths under the blaster's root; \"\" is the root).",
        "--   Parts: { name, centre, node } for each rendered part: the import's part of that name",
        "--     nearest the centre (import space: 100 studs per Unity unit, Z flipped) follows the node.",
        "--   States: { name, clip or false (a state the Animator never reaches) }; Default: the first.",
        "--   Transitions: { from (0: any state), to, trigger or false, exit time (normalised) or false,",
        "--     duration, duration is in seconds (else normalised) }.",
        "--   Clips: Length, Loop, Fps, Tracks[node] = { x, y, z, qx, qy, qz, qw, ... } per frame: the node's",
        "--     movement from its rest pose (import space, applied on the left); Hidden[node] = \"0101..\"",
        "--     per frame (1: hidden, with everything under it).",
        "return {",
    ]
    for weapon in ["Pistol", "SMB", "AB", "Shotblaster", "Sniper"]:
        docs = load_docs(os.path.join(ASSETS, LOOKS[weapon]))
        animator = next(((k, b) for k, (t, b) in docs.items() if t == "95"), None)
        if not animator:
            continue
        gid = re.search(r"m_GameObject: \{fileID: (-?\d+)\}", animator[1]).group(1)
        guid = re.search(r"m_Controller: \{fileID: \d+, guid: (\w+)", animator[1])
        controller = guid and load_controller(guid.group(1))
        if not controller:
            continue
        states, default, transitions = controller
        h = _AnimPose(docs, None)
        h.root_tid = h.tr_of_go[gid]
        # Only the states the Animator can reach (the controllers keep a few unused ones).
        reach, todo = {default}, [default]
        while todo:
            src = todo.pop()
            for t in transitions:
                if t[0] in (src, 0) and t[1] not in reach:
                    reach.add(t[1])
                    todo.append(t[1])
        states = [(n, c if i + 1 in reach else None) for i, (n, c) in enumerate(states)]
        clips = {}
        for _, clip in states:
            if clip and clip not in clips:
                clips[clip] = load_clip(clip)
        paths = sorted({path for curves, _, _ in clips.values() for _, path in curves})
        nodes = [(p, h.find(p)) for p in paths]
        nodes = [(p, t) for p, t in nodes if t]
        node_index = {t: i + 1 for i, (_, t) in enumerate(nodes)}
        node_tids = {t for _, t in nodes}

        # Every rendered part, by the node it moves with (its nearest animated ancestor).
        centres = {}
        for name, verts, tid, _ in h.meshes():
            pts = [h.world_point(tid, v) for v in verts]
            centres[tid] = tuple((min(q[i] for q in pts) + max(q[i] for q in pts)) / 2 for i in range(3))
        parts = []
        for g in h.renderers:
            tid = h.tr_of_go.get(g)
            if not tid:
                continue
            node, t = None, tid
            while t != "0" and t in h.tr:
                if t in node_tids:
                    node = node_index[t]
                    break
                t = h.local(t)[3]
            if node is None:
                continue
            c = centres.get(tid) or h.world(tid)
            parts.append((h.name(tid), (c[0] * 100, c[1] * 100, -c[2] * 100), node))
        parts.sort()

        rest = {t: h.matrix(t) for t in node_tids}
        lines.append("\t%s = {" % weapon)
        lines.append("\t\tNodes = { %s }," % ", ".join('"%s"' % p for p, _ in nodes))
        lines.append("\t\tParts = {")
        vec = lambda v, d=4: "{ %s }" % ", ".join(num(round(x, d)) for x in v)
        for name, c, node in parts:
            lines.append("\t\t\t{ \"%s\", %s, %d }," % (name, vec(c), node))
        lines.append("\t\t},")
        lines.append("\t\tStates = { %s }," % ", ".join('{ "%s", %s }' % (n, '"%s"' % c if c else "false") for n, c in states))
        lines.append("\t\tDefault = %d," % default)
        lines.append("\t\tTransitions = {")
        for src, dst, trig, exit_time, dur, fixed in transitions:
            lines.append("\t\t\t{ %d, %d, %s, %s, %s, %s }," % (
                src, dst, '"%s"' % trig if trig else "false", num(round(exit_time, 4)) if exit_time is not None else "false",
                num(round(dur, 4)), "true" if fixed else "false"))
        lines.append("\t\t},")
        lines.append("\t\tClips = {")
        for clip, (curves, length, loop) in sorted(clips.items()):
            frames = max(1, int(round(length * ANIM_FPS))) + 1
            tracks, hidden = {}, {}
            for f in range(frames):
                t = min(length, f / ANIM_FPS)
                h.override = {}
                active = {}
                for (kind, path), keys in curves.items():
                    tid = h.find(path)
                    if not tid:
                        continue
                    v = _hermite(keys, t)
                    pos, rot = h.override.get(tid, (None, None))
                    if kind == "pos":
                        pos = v
                    elif kind == "euler":
                        rot = _euler_quat(v)
                    else:
                        active[tid] = v > 0.5
                    h.override[tid] = (pos, rot)
                for _, tid in nodes:
                    d = _to_import(_m_mul(h.matrix(tid), _m_inv(rest[tid])))
                    q = _m_quat(d)
                    tracks.setdefault(tid, []).append((d[0][3], d[1][3], d[2][3]) + q)
                    off, t2 = False, tid
                    while t2 != "0" and t2 in h.tr:
                        off = off or active.get(t2) is False
                        t2 = h.local(t2)[3]
                    hidden.setdefault(tid, []).append("1" if off else "0")
            lines.append("\t\t\t[\"%s\"] = {" % clip)
            lines.append("\t\t\t\tLength = %s, Loop = %s, Fps = %d," % (num(round(length, 4)), "true" if loop else "false", ANIM_FPS))
            lines.append("\t\t\t\tTracks = {")
            for _, tid in nodes:
                rows = tracks[tid]
                still = all(abs(x) < 1e-4 for r in rows for x in r[:3]) and all(abs(r[3]) + abs(r[4]) + abs(r[5]) < 1e-5 for r in rows)
                if still:
                    continue
                if all(max(abs(a - b) for a, b in zip(r, rows[0])) < 1e-5 for r in rows):
                    rows = rows[:1]
                flat = []
                for r in rows:
                    flat += [num(round(x, 4)) for x in r[:3]] + [num(round(x, 5)) for x in r[3:]]
                lines.append("\t\t\t\t\t[%d] = { %s }," % (node_index[tid], ", ".join(flat)))
            lines.append("\t\t\t\t},")
            lines.append("\t\t\t\tHidden = {")
            for _, tid in nodes:
                if "1" in hidden[tid]:
                    lines.append("\t\t\t\t\t[%d] = \"%s\"," % (node_index[tid], "".join(hidden[tid])))
            lines.append("\t\t\t\t},")
            lines.append("\t\t\t},")
        lines.append("\t\t},")
        lines.append("\t},")
    lines += ["}", ""]
    out = os.path.join(ROOT, "roblox", "src", "shared", "BlasterAnims.luau")
    open(out, "w", encoding="utf-8").write("\n".join(lines))
    print("blaster animations -> %s" % os.path.relpath(out, ROOT))


def main():
    for name, (scene_rel, prefab_rel) in LEVELS.items():
        extract(name, scene_rel, prefab_rel)
    extract_blasters()
    extract_blaster_anims()


if __name__ == "__main__":
    sys.exit(main())
