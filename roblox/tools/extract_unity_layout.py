#!/usr/bin/env python3
"""Extracts the Arena's gameplay markers from the Unity project into a Luau module.

Reads Assets/Scenes/GameScene.unity and the Environment prefab it places, and writes
roblox/src/shared/Levels/ArenaLayout.luau with, in Unity world units:
  - PlayerSpawns: SP1..SP4
  - EnemySpawns:  every object tagged "SpawnPoint"
  - BossSpawns:   objects named "BossSpawnPoint*" (empty means "use EnemySpawns")
  - HealthPacks / Weapons: positions of the HealthPack and WeaponPickup prefab instances

Run from the repository root:  python3 roblox/tools/extract_unity_layout.py
Only the standard library is used; the Unity YAML is parsed with regular expressions.
"""
import math
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ASSETS = os.path.join(ROOT, "Assets")
SCENE = os.path.join(ASSETS, "Scenes", "GameScene.unity")
ENVIRONMENT = os.path.join(ASSETS, "Prefabs", "Maps", "Environment.prefab")
OUT = os.path.join(ROOT, "roblox", "src", "shared", "Levels", "ArenaLayout.luau")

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
        self.go = {k: b for k, (t, b) in docs.items() if t == "1"}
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

    def objects(self):
        for gid, body in self.go.items():
            tid = self.tr_of_go.get(gid)
            if tid:
                yield field(body, "m_Name") or "", field(body, "m_TagString") or "", self.world(tid)


def guid_of(path):
    meta = open(path + ".meta", encoding="utf-8").read()
    return re.search(r"guid: ([0-9a-f]+)", meta).group(1)


def prefab_instances(scene_text, guid):
    """Root positions of the scene's instances of one prefab (parented at the scene root)."""
    out = []
    for block in re.split(r"\n--- ", scene_text):
        if not block.startswith("!u!1001 ") or ("m_SourcePrefab: {fileID: 100100000, guid: " + guid) not in block:
            continue
        pos = {}
        for m in re.finditer(r"propertyPath: m_LocalPosition\.([xyz])\n\s+value: (-?[\d.e-]+)", block):
            pos.setdefault(m.group(1), float(m.group(2)))
        out.append((pos.get("x", 0.0), pos.get("y", 0.0), pos.get("z", 0.0)))
    return out


def fmt(v):
    return "{ %s, %s, %s }" % tuple(("%.3f" % c).rstrip("0").rstrip(".") for c in v)


def main():
    scene = Hierarchy(load_docs(SCENE))
    env = Hierarchy(load_docs(ENVIRONMENT))  # placed at the origin with no rotation in GameScene

    players = {}
    enemies, bosses = [], []
    for h in (scene, env):
        for name, tag, pos in h.objects():
            if re.fullmatch(r"SP[1-4]", name):
                players[name] = pos
            elif tag == "SpawnPoint":
                enemies.append(pos)
            elif name.startswith("BossSpawnPoint"):
                bosses.append(pos)

    scene_text = open(SCENE, encoding="utf-8").read()
    health, weapons = [], []
    for prefab, kind in PICKUP_PREFABS.items():
        for pos in prefab_instances(scene_text, guid_of(os.path.join(ASSETS, "Prefabs", prefab))):
            (health if kind == "HealthPack" else weapons).append((kind, pos))

    enemies.sort()
    lines = [
        "--!strict",
        "-- GENERATED by roblox/tools/extract_unity_layout.py from Assets/Scenes/GameScene.unity",
        "-- and Assets/Prefabs/Maps/Environment.prefab. Unity world units; do not edit by hand.",
        "return {",
        "\tPlayerSpawns = {",
    ]
    lines += ["\t\t%s, -- %s" % (fmt(players[k]), k) for k in sorted(players)]
    lines += ["\t},", "\tEnemySpawns = {"]
    lines += ["\t\t%s," % fmt(p) for p in enemies]
    lines += ["\t},", "\tBossSpawns = {"]
    lines += ["\t\t%s," % fmt(p) for p in bosses]
    lines += ["\t},", "\tHealthPacks = {"]
    lines += ["\t\t%s," % fmt(p) for _, p in health]
    lines += ["\t},", "\tWeapons = {"]
    lines += ["\t\t{ Weapon = \"%s\", Position = %s }," % (k, fmt(p)) for k, p in weapons]
    lines += ["\t},", "}", ""]
    open(OUT, "w", encoding="utf-8").write("\n".join(lines))
    print("players %d, enemy spawns %d, boss spawns %d, health packs %d, weapons %d -> %s"
          % (len(players), len(enemies), len(bosses), len(health), len(weapons), os.path.relpath(OUT, ROOT)))


if __name__ == "__main__":
    sys.exit(main())
