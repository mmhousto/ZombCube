# ZombCube for Roblox

A Roblox port of ZombCube, written in Luau and synced into Roblox Studio with [Rojo](https://rojo.space).
The gameplay numbers (waves, enemy speeds and damage, weapons, power-ups, prices) come from the Unity
project, and each Luau file says which Unity script or asset it ports.

Photon PUN isn't used. Roblox runs the networking itself: every Roblox server is one shared game, the
server owns the game state, and players' clients only send what they want to do.

## Getting it into Studio

1. Install Rojo: `aftman install` (with [Aftman](https://github.com/LPGhatguy/aftman)), or install the Rojo Studio plugin plus CLI 7.7.
2. From this folder run `rojo serve`, open a new Baseplate in Studio, and click **Connect** in the Rojo plugin.
3. Delete the Baseplate part and the default SpawnLocation (the game builds its own map).
4. **Game Settings → Security → Enable Studio Access to API Services** (to test saving), then Play.
5. **Game Settings → Places → Max Players: 8** (or the place's configuration in the Creator Dashboard).
   Lobbies are 8 players (`Config.MaxPlayers`); the server warns in Output if the setting differs.

`rojo serve` live-syncs code only. Live sync can't create MeshParts (their meshes come out empty), so the
level maps and imported models are **not** in `default.project.json`. Put them into the place once by hand:
in Explorer, right-click **ServerStorage → Insert from File…**, pick `assets/ArenaMap.rbxm`, `assets/SpaceshipMap.rbxm`
and `assets/TheatreMap.rbxm`, and name them `ArenaMap`, `SpaceshipMap` and `TheatreMap`; then save the place.
Rojo leaves them alone.

To build a complete place file, maps included, without Studio: `rojo build place.project.json -o ZombCube.rbxl`.

## Selling coins for Robux

Coins are sold as **Developer Products** (consumable, can be bought again):

1. Publish the place, then in the Creator Dashboard open the experience → **Monetization → Developer Products**.
2. Create one product per pack: 1, 5, 10, 25 and 100 Coins. You set the Robux price there
   (`CoinProducts.luau` has suggested prices close to the $0.99–$19.99 packs).
3. Paste each product's ID into `src/shared/CoinProducts.luau`. Packs left at `0` stay hidden.

How purchases stay safe (`src/server/Services/PurchaseService.luau`):
- Coins are only ever added on the server, in `ProcessReceipt`, which Roblox calls after it has charged the player.
- Each purchase ID is saved in the player's profile in the **same save** as the coins, and Roblox is told
  the purchase is done only after that save succeeds, so a purchase is granted exactly once, even if a server crashes.
- Profiles are session-locked, so two servers can't both write a profile and duplicate coins.
- The store's prices live on the server (`Cosmetics.luau` is read by the server); the client only sends "buy item X".

Roblox's rules for paid items apply: [Monetization policy](https://create.roblox.com/docs/production/monetization).

## My Avatar skin

A skin that swaps the bean for the player's own Roblox avatar (`avatar` in `Cosmetics.luau`, `Shared/AvatarSkin.luau`).
It's sold only for Robux, as Developer Product `3747026051` (price it in the dashboard), bought once and
kept in the profile, and it's never in any case. It changes looks only: the bean stays underneath, invisible,
and still collides and takes hits. `AvatarSkinService` builds each player's avatar when they join (scaled to the
bean's height, so the shop's preview can show it before buying) and other clients animate it (idle, run, fall:
`AvatarAnimator`). The avatar keeps an inert Humanoid (no state machine), which classic clothes and body colours
need, and the held blaster sits in its right hand, held out in front (Roblox's "toolnone" pose) and tilted up or down to where
the player looks (the `AimPitch` remote: whole degrees, clamped to ±80, at most 20 a second; sent only while wearing it). A second purchase by someone who already owns it (two prompts at once) gives coins instead.

## Cases

Four cases (`src/shared/Crates.luau`; rolled on the server in `CrateService.luau`):

| Case | Price | Odds: Rare / Epic / Legendary / Mythic (+ Common / Uncommon) |
|---|---|---|
| Blaster Case | 50 R$ (Developer Product) | 78.5 / 18 / 3 / 0.5 |
| Skin Case | 250 R$ (Developer Product) | 78.5 / 18 / 3 / 0.5 |
| Blaster Points Case | 30,000 points | 24 / 5 / 1 / 0.01 (+ 39.99 / 30) |
| Skin Points Case | 150,000 points | 24 / 5 / 1 / 0.01 (+ 39.99 / 30) |

- **Shop:** each case card has **View**, which opens the case's screen: its price, the tier odds of the next
  open, how many opens until the guaranteed Epic and Legendary or better, and **Open**, **Open 10**, **Odds**
  and **Close**.
- **10-case bundles** (Robux cases): 10 for the price of 9 (suggested 450 R$ and 2,250 R$), opened at once with
  at least one Epic or better (bad-luck protection guarantees it). Developer Products: Blaster Bundle
  `3746131407`, Skin Bundle `3746131287` (`Bundle` in `Crates.luau`); set their prices in the dashboard.
- **Free daily case:** one Blaster Points Case a day (UTC), from its screen's **Open FREE** button;
  while it's waiting, a line at the bottom of the HUD says so. `Crates.DailyFree` picks the case.
- **Mythic** items (Eclipse, Aurora, Prismatic, Nebula; `CaseOnly` in `Cosmetics.luau`) can't be bought: they only drop from
  cases (0.5% in Robux cases, 0.01% in points cases). Mark new case-only cosmetics `CaseOnly = true` and they join the tier.
- **Bad-luck protection (Robux cases):** the 10th open in a row without an Epic or better gives one,
  and the 40th without a Legendary or better gives one (Legendary or Mythic). The counts are saved per case.
- **No repeats:** you only get items you don't own from the tier rolled; duplicates only come once the
  whole tier is owned, and give back at most 3 coins (Blaster), 12 coins (Skin) or a quarter of a points case's price.
- **Odds shown before buying:** the shop's Odds view shows that player's exact odds for the next open
  (owned items, bad-luck protection), built from the same code the server rolls with. Robux cases are
  "paid random items": players restricted by `PolicyService` can't buy them.
- **Adding cosmetics:** an item's tier comes from its price (`Crates.TierOf`), so price new items inside a
  tier's band. Then run `python3 -I tools/case_report.py`: it prints each case's value against its price
  (target: Robux cases 100-120% at the 100-coin pack rate, points cases 90-110%) and warns if a case drifts.
- Set the Robux prices on the two case products in the Creator Dashboard; the game shows whatever price is set there.

## What maps to what

| Unity | Roblox |
|---|---|
| `GameManager.cs`, `Spawner.cs`, `SpawnPointPicker.cs` | `server/Services/GameService.luau` |
| `EnemyAI.cs`, `DupeCube.cs`, `ShieldedCube.cs`, `BossCube.cs`, `BossProjectile.cs`, Armor | `server/Services/EnemyService.luau` |
| `ShootProjectile.cs`, `FullyAuto.cs`, `AssaultBlaster.cs`, `Shotblaster.cs`, `SniperBlaster.cs`, `TripleShot.cs`, `LaunchGrenade.cs`, `Grenade.cs`, `Projectile*.cs` | `server/Services/CombatService.luau`, `Projectiles.luau` |
| `HealthPack.cs`, `WeaponPickup.cs`, `HandlePowerups.cs`, `FlashingDestroy.cs` | `server/Services/PickupService.luau` |
| `BossRoof.cs`, `RoofPart.cs` | `server/Services/MapService.luau` (`RoofPart` attribute) |
| `PlayerManager.cs` health/points, `SaveData`/`SaveSystem`/cloud save | `GameState.luau`, `DataService.luau` (DataStore) |
| `PurchaseFulfillment.cs`, `SteamCoinStore.cs`, Cloud Code | `PurchaseService.luau` (Developer Products) |
| `InventoryManager.cs`, `CosmeticDatabase.asset` | `StoreService.luau`, `shared/Cosmetics.luau` (generated: all 29 items, same prices) |
| `LevelBuilderKit.cs`, `SpaceshipLevelBuilder.cs`, `MovieTheatreLevelBuilder.cs` | `shared/Levels/LevelGeometry.luau`, `Spaceship.luau`, `Theatre.luau` (box-for-box ports) |
| Arena (`GameScene.unity`) spawn points and pickups | `shared/Levels/ArenaLayout.luau`, generated by `tools/extract_unity_layout.py` |
| HUD, store and menus | `client/Controllers/*.luau` |

Distances are in Unity units in `Config.luau`, converted with `WORLD_SCALE` (1.5 studs per unit,
because the Unity player is 3.4 units tall and a Roblox avatar about 5 studs).

Players are beans, like the Unity Player prefab: `server/Services/BeanCharacter.luau` builds a capsule
(1.5 x 5.1 studs, camera at Unity's eye height) and puts it in StarterPlayer as `StarterCharacter`, in place
of each player's avatar. Its shape and how skins dress it are in `shared/Bean.luau`, which the shop also uses
for its turning preview bean (click an item to try it on). For a smoother capsule, add a MeshPart named `Bean`
to `ReplicatedStorage.Assets`; a `StarterCharacter` you place in StarterPlayer yourself is left as it is.

### Controls
Hold left mouse to fire (every weapon fires while held, like Unity), **R** reload, **1–4**, scroll wheel
(up: next, down: previous) or tap **Q** to swap; hold **Q** (gamepad **Y**, or the Swap touch button) for
0.75 s to open the weapon wheel (click a slot, press the D-pad toward it, or point the left stick and
press **A**; **Q** again closes it). You carry the starting Pistol and up to three bought weapons
(`Config.WeaponSlots`; grenades don't count and aren't on the wheel): buying a fourth replaces the one in
hand, or the first if the Pistol is in hand. The Pistol is never replaced. With the Sniper, click the **right mouse button** to aim down its scope and again to stop (gamepad: click the **right stick**; touch: the **Aim** button, shown only with the Sniper), still moving and jumping. Hold **G** to cook a grenade and release to throw, hold **E** at a health pack or weapon to buy,
**B** for the store, **M** for Settings (music and effects volume, Invite Friends). While you're down you
spectate a teammate who is still up: click (R1 / A, or the Next touch button) for the next one. The **Invite**
button (or **I**) opens Roblox's friend invite. Gamepad and touch buttons are bound too. The mouse cursor is hidden while playing and shows in any menu.

On a controller, **View** (Back/Select) opens a menu (**P** opens it on PC too) of Shop, Stats, Settings and Invite Friends. In any menu
(and on the game-over vote) the D-pad or left stick moves the highlight, **A** presses and **B** goes back or
closes; **LB / RB** change tabs in the Shop and Stats; **View** again closes everything. Fire R2, grenade L2, reload B, buy X, swap Y (hold for the wheel),
jump A.

The first-person blasters play their Unity Animator clips (fire, reload, out of ammo, the sniper's bolt):
`shared/BlasterAnims.luau` is generated from `Assets/Prefabs/Gun Prefab/Animations` by
`tools/extract_unity_layout.py` and played by `client/Controllers/BlasterAnimator.luau`.

## Differences from Unity (because it's Roblox)

- **Multiplayer instead of solo / couch co-op / Party.** Everyone on a server plays one game. Chill co-op
  rules by default (downed players come back next wave; the game ends when everyone is down); set
  `Config.Coop.Chill = false` for Hardcore. Score is per player, as in Party mode.
- **Going down costs your loadout:** you come back with only the starting Pistol (bought weapons, grenades and
  running power-ups are lost), but keep your points to buy weapons again.
- **Falling out of the level puts you down**, and so does Roblox's **Reset Character** button (server-side, in play
  only). In the Arena the cubes climb the outer walls all the way up after a player standing on top. (A level can
  also set `OuterWallsOutOfBounds` to send players on its outer walls back to a spawn; none does now.)
- **Points are banked (and saved) at the end of every wave**, and when you leave (in Unity, at game over only).
  The in-game score doesn't change; spending already-banked points in game takes them back out of the bank.
- **Power-ups:** at most 10 drops wait on the map at once (`Config.Powerups.MaxOnMap`), and speed boosts top out
  at 3x speed (`Config.Player.MaxWalkSpeed`; Unity allowed 4x).
- **Name tags** show each other player's name and health above their bean, through walls (Roblox's own
  name and health display doesn't appear over the bean).
- **After a boss dies** the game just carries on (Unity asked whether to keep playing). Bosses come on wave 50,
  then every 10 waves up to 100 (as in Unity), then every 5 waves after that (Unity had none past 100).
  A boss still alive when the next boss wave comes stays, so several can be up at once: each gets its own
  health bar, stacked under the first, and the roof stays lifted until the last one dies.
- **Next level** is chosen by vote on the game-over screen instead of a level-select menu.
- Grenades are thrown with their own key instead of being swapped to like a weapon.
- Achievements and leaderboards are rebuilt on Roblox (saved profiles and OrderedDataStores, see below);
  ads, rewarded ads, sign-in and Steam features are not ported.

## Still to do for a full 1:1 port

These need the Unity Editor or your Roblox account, so they couldn't be done from the code alone:

1. **Imported levels.** `assets/ArenaMap.rbxm`, `assets/SpaceshipMap.rbxm` and `assets/TheatreMap.rbxm` (the Unity
   levels exported as FBX, all parts anchored) go in **ServerStorage** (inserted by hand, see above, or by
   `rojo build place.project.json`), and the game copies the current level into Workspace. Keep them in `assets/`, not `src/`: anything under `src/shared` goes to
   ReplicatedStorage, where clients download it and the game doesn't look.
   - **Lining up is automatic.** The 3D Importer shrinks each model to fit the 2048-stud part limit and puts it
     wherever it lands, so the game scales and moves it until uniquely named parts sit on their Unity positions
     (the layouts' `Anchors`). Set `ShowMarkers = true` on a map to see the spawn points in Studio. `Scale`,
     `RotationY` and `Offset` attributes still override it.
   - Spawn points, pickups, point lights and anchors come from the Unity scenes (`*Layout.luau`; regenerate with
     `python3 tools/extract_unity_layout.py` after changing a scene). The FBX loses lights, so they're re-added.
   - Unity minimap icons (`MinimapIconSqaure*`) are removed when a map loads.
   - Plain box meshes (126 in the Arena, 239 in the Spaceship, 335 in the Theatre) are rebuilt as Roblox Parts after
     lining up, because huge imported box meshes flicker and show through, and the FBX carries no textures. Spaceship
     and Theatre boxes get their Unity material's colour, Roblox material and texture. `KeepMeshes = true` skips it.
   - The Arena always uses the Sci-Fi texture pack: in Unity each object's `MaterialForLevel` picked its material by
     pack, and the extractor takes the second (Sci-Fi) one. Coloured materials (`Texture_2_Blue`, ...) tint the
     texture on the rebuilt Parts. The other meshes (stairs, arches, pipes, doors, ...) get Texture_2 in their material's
     colour, as Textures that Roblox projects onto each mesh from its six sides.
   - Stairs: the importer gives each staircase mesh a simplified collision shape (a solid block), and a script
     can't change it. The game turns the stairs mesh's collision off and covers it with an invisible ramp
     (`StairRamps`), which players and cubes walk up. The ramps come from the Unity "Stairs" meshes (the layout's `Stairs`).
   - After re-importing a map: anchor all its parts, move it to ServerStorage, *Save to File* over its `.rbxm` in
     `assets/`, and delete any copy left in Workspace. The game removes level models left in Workspace and anchors loose parts
     there, printing what it did in Output.

2. **Models, textures and sounds.** The uploaded assets are a folder in the place, `ReplicatedStorage.Assets`
   (a copy is in `assets/Assets.rbxm`; it isn't live-synced, as it holds MeshParts). Their asset IDs are in
   `src/shared/AssetIds.luau`: sounds (weapon fire with the Unity pitches, grenade click and explosion, hit,
   zombie groans, friendly-fire lines, UI click), power-up icons, level pictures for the vote, the enemy face,
   the patterned cosmetics' textures, and the Sci-Fi texture pack's diffuse maps. Power-up drops use the models
   in that folder (`TripleShotPowerup`, `FullyAutoPowerup`, `GrenadePowerUp`), else their icon.
   Blasters are `ReplicatedStorage.Assets.Blasters` (see `src/shared/Assets.luau`); x2/x3 drops show their text. **Check each third-party pack's licence** (Sci-Fi Texture Pack,
   Lowylpoly, MATTS, JakesMagicalBox, StarterAssets): some asset-store licences don't allow re-uploading.
3. **Stats, leaderboards and achievements.** The **Stats (N)** screen shows lifetime stats and best waves,
   the global leaderboards (highest wave per level and mode, and lifetime cubes and points; OrderedDataStores,
   `src/shared/Leaderboards.luau`) and the achievements (`src/shared/Achievements.luau`, the Unity list). The
   player list shows each player's Score and Cubes this game. To make achievements Roblox badges, create a badge
   per achievement on the Creator Hub and put its ID in `BadgeId`; players who already earned one get the badge
   when they next join. Leaderboards and saving need Studio API access (Game Settings > Security) to test in Studio.
   A game counts as Solo only if the player was alone in it from start to finish; otherwise it counts for that
   game's co-op mode. Players vote Chill or Hard for the next game on the game-over screen (ties keep the mode;
   the first game uses `Config.Coop.Chill`).
4. **Music.** Upload `Assets/Audio/BackgroundMusic/airtone.mp3` ("blackSnow" by airtone, from ccMixter) as
   audio on the Creator Hub and put its ID in `MUSIC` in `src/shared/AssetIds.luau` (0 plays no music). It's
   licensed CC BY 3.0, which requires credit: the Settings screen shows it (`AssetIds.MusicCredit`); also
   credit it in the experience description, e.g. *Music: "blackSnow" by airtone (ccMixter), CC BY 3.0*.
5. **Main menu / cutscene** from Unity aren't ported; the game drops players straight into the current match.

## Checking the code

The Luau here hasn't been run in Studio yet. Before publishing, play-test in Studio (solo, and
**Test → Clients and Servers** with 2–4 players) and run a linter such as
[selene](https://github.com/Kampfkarren/selene) (`selene src`) or [luau-lsp](https://github.com/JohnnyMorganz/luau-lsp).

## Testing the boss (Studio only)

These tools only exist in Studio: the server never creates them in a live game, and it checks
every request itself. A game that used them isn't saved to your profile.

- **Dev panel:** press Play, then click **Dev (K)** under Stats, or press **K**. Pick a level, jump to wave 49 or 50 (or any wave),
  spawn a boss now (again for several at once), drop the oldest to 5 health to test the kill by shooting, kill it, clear the
  cubes, turn on god mode, **unlock all cosmetics** (Mythic included, for this session only: they're never
  saved, so your real profile doesn't change), get **3 random weapons** (replacing the ones you carry), or show the
  **mobile controls** on your PC (the on-screen Fire / Reload / Swap / Nade buttons phones get; the mouse is
  freed to click them, so hold the right mouse button to look around). For the thumbstick and real touch,
  use Studio's device emulator (Test > Device), where the buttons show on their own.
- **Automatic boss test:** select **Workspace**, add a boolean attribute `BossSmokeTest` set to
  true, and press **Run** (F8, not Play; in Play the attribute is ignored). For every level and every boss spawn point it spawns
  the boss and checks that it hovers at its Unity height over the floor, isn't stuck in a wall, lifts
  the roof, can walk to the player spawns, and that killing it fires the death signals, clears
  the boss bar and brings the roof back. Then it spawns two bosses at once and checks there are two bars
  and that the roof stays up until both are dead. The results are printed in Output as PASS, WARN or FAIL
  per level, and kept in the Workspace attribute `BossSmokeTestResult`. Remove the attribute
  before you publish (it's ignored outside Studio anyway).

  The boss's attacks need a player to aim at, so check those by hand with the dev panel.
