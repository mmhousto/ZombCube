#!/usr/bin/env python3
"""Case value report: run after changing case odds or prices, or adding cosmetics.

    python3 -I roblox/tools/case_report.py

Reads src/shared/Cosmetics.luau, Crates.luau and CoinProducts.luau and prints, per case, the
chance of each tier (with bad-luck protection averaged in for Robux cases), the average value of
one open for a new player, the average duplicate refund once everything is owned, and the value
as a share of the price:
  * Robux cases: value in coins x the best coin pack rate (R$ per coin) / the case's price.
    Aim for 100-120%: priced to be affordable, a little better than buying coins in bulk, and well over the small
    packs, and a real item every time.
  * Points cases: value in points (coin items at the Convert rate) / the price. Aim for 90-110%.
  * Duplicates: the average refund must stay well under the price, or a full collection opens
    cases for profit forever.
The tier bands below mirror Crates.TierOf: keep them in step if that changes.
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "src", "shared")
TIERS = ["Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic"]
EPIC_UP = ("Epic", "Legendary", "Mythic")
LEGEND_UP = ("Legendary", "Mythic")


def read(name):
    with open(os.path.join(ROOT, name), encoding="utf-8") as f:
        return f.read()


def tier_of(currency, blaster_price, case_only):  # Crates.TierOf
    if case_only:
        return "Mythic"
    if currency == "Points":
        return "Common" if blaster_price <= 500 else "Uncommon"
    if blaster_price <= 7:
        return "Rare"
    if blaster_price <= 40:
        return "Epic"
    return "Legendary"


def main():
    cosmetics = read("Cosmetics.luau")
    crates = read("Crates.luau")
    coins = read("CoinProducts.luau")

    items = {t: [] for t in TIERS}
    for m in re.finditer(r'Id = "(\w+)", Name = "([^"]+)", Currency = "(\w+)", BlasterPrice = (\d+), SkinPrice = (\d+)(.*)', cosmetics):
        cid, name, cur, bp, sp, rest = m.groups()
        if cid == "default" or cur == "Robux":  # Robux items are never in cases
            continue
        items[tier_of(cur, int(bp), "CaseOnly = true" in rest)].append({"Name": name, "Currency": cur, "Blaster": int(bp), "Skin": int(sp)})

    weights = {}
    for m in re.finditer(r"^\t(\w+) = \{ (Common[^}]*) \}", crates, re.M):
        weights[m.group(1)] = {k: int(v) for k, v in re.findall(r"(\w+) = (\d+)", m.group(2))}
    total = int(re.search(r"M\.WeightTotal = (\d+)", crates).group(1))
    points_per_coin = int(re.search(r"M\.PointsPerCoin = (\d+)", crates).group(1))
    pity = re.search(r"M\.Pity = \{ EpicAt = (\d+), LegendaryAt = (\d+) \}", crates)
    epic_at, legend_at = int(pity.group(1)), int(pity.group(2))
    refund_div = int(re.search(r"return crate\.Price // (\d+)", crates).group(1))

    packs = [(int(c), int(r)) for c, r in re.findall(r"Coins = (\d+), Name = \"[^\"]*\", SuggestedRobux = (\d+)", coins)]
    best_rate = min(r / c for c, r in packs)

    cases = []
    for m in re.finditer(r"^\t\{ Id = \"(\w+)\", Name = \"([^\"]+)\", Slot = \"(\w+)\", Currency = \"(\w+)\", ProductId = \d+, Price = (\d+)(.*)$", crates, re.M):
        cid, name, slot, cur, price, rest = m.groups()
        bundle = re.search(r"Bundle = \{([^}]*)\}", rest)
        if bundle:
            rest = rest.replace(bundle.group(0), "")
        extra = dict((k, int(v)) for k, v in re.findall(r"(\w+) = (\d+)", rest))
        if bundle:
            extra["Bundle"] = dict((k, int(v)) for k, v in re.findall(r"(\w+) = (\d+)", bundle.group(1)))
        extra.update(re.findall(r'(Weights) = "(\w+)"', rest))
        cases.append({"Id": cid, "Name": name, "Slot": slot, "Currency": cur, "Price": int(price), **extra})

    print(f"Best coin pack rate: {best_rate:g} R$ per coin. Convert rate: {points_per_coin:,} points per coin.\n")
    for case in cases:
        cur, slot = case["Currency"], case["Slot"]
        w = weights[case.get("Weights", cur)]

        def value(item):  # what the item is worth in this case's currency
            p = item[slot]
            if cur == "Robux":
                return p if item["Currency"] == "Coins" else max(1, -(-p // points_per_coin))
            return p if item["Currency"] == "Points" else p * points_per_coin

        def refund(item):  # Crates.DuplicateValue
            v = value(item)
            if cur == "Robux":
                return min(max(v, 1), max(1, case.get("MaxRefundCoins", v)))
            return min(v, case["Price"] // refund_div)

        rates = tier_rates(w, cur == "Robux", epic_at, legend_at)
        ev = sum(rates[t] * avg([value(i) for i in items[t]]) for t in TIERS if items[t])
        dupe = sum(rates[t] * avg([refund(i) for i in items[t]]) for t in TIERS if items[t])
        if cur == "Robux":
            price = case.get("SuggestedRobux", 0)
            unit = "coins"
            share = ev * best_rate / price if price else 0
            dupe_share = dupe * best_rate / price if price else 0
            price_text = f"{price} R$ (set in the dashboard)"
        else:
            price = case["Price"]
            unit = "points"
            share = ev / price
            dupe_share = dupe / price
            price_text = f"{price:,} points"
        print(f"{case['Name']}: {price_text}")
        print("  tier chances" + (" with bad-luck protection" if cur == "Robux" else "") + ": "
              + ", ".join(f"{t} {rates[t] * 100:.2f}%" for t in TIERS if w.get(t, 0) > 0))
        print(f"  new player: {ev:,.1f} {unit} an open on average = {share * 100:.0f}% of the price")
        print(f"  full collection: duplicates give {dupe:,.1f} {unit} on average = {dupe_share * 100:.0f}% of the price")
        if cur == "Robux":
            top = rates["Legendary"] + rates["Mythic"]
            if top > 0:
                print(f"  a Legendary or better every {1 / top:.1f} opens on average (at most {legend_at})")
            if rates["Mythic"] > 0:
                print(f"  a Mythic every {1 / rates['Mythic']:.0f} opens on average (no guarantee)")
        b = case.get("Bundle")
        if b and b.get("SuggestedRobux"):
            bshare = ev * b["Count"] * best_rate / b["SuggestedRobux"]
            print(f"  bundle: {b['Count']} for {b['SuggestedRobux']} R$ = {bshare * 100:.0f}% of its price")
        if cur == "Robux" and not 1.0 <= share <= 1.2:
            print("  ! outside the 100-120% target")
        if cur == "Points" and not 0.9 <= share <= 1.1:
            print("  ! outside the 90-110% target")
        if dupe_share >= 1:
            print("  ! duplicates are worth the price or more: endless loop")
        print()
    for key, ws in weights.items():
        if sum(ws.values()) != total:
            print(f"! {key} weights don't add up to {total}")
            sys.exit(1)


def avg(xs):
    return sum(xs) / len(xs)


def tier_rates(w, has_pity, epic_at, legend_at):
    """The long-run share of each tier, following Crates.TierWeights and NextPity exactly."""
    base = {t: w.get(t, 0) for t in TIERS}
    if not has_pity:
        s = sum(base.values())
        return {t: base[t] / s for t in TIERS}
    dist = {(0, 0): 1.0}
    seen = {t: 0.0 for t in TIERS}
    opens = 4000
    for _ in range(opens):
        nxt = {}
        for (e, l), p in dist.items():
            ws = dict(base)
            if l >= legend_at - 1:
                ws = {t: (ws[t] if t in LEGEND_UP else 0) for t in TIERS}
            elif e >= epic_at - 1:
                ws = {t: (ws[t] if t in EPIC_UP else 0) for t in TIERS}
            s = sum(ws.values())
            for t in TIERS:
                if ws[t] == 0:
                    continue
                q = p * ws[t] / s
                seen[t] += q
                ne = 0 if t in EPIC_UP else e + 1
                nl = 0 if t in LEGEND_UP else l + 1
                nxt[(ne, nl)] = nxt.get((ne, nl), 0) + q
        dist = nxt
    return {t: seen[t] / opens for t in TIERS}


if __name__ == "__main__":
    main()
