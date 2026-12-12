# PickupSpawnerV1

A UT2004 mutator that scatters pickups around the map and keeps topping the
map up while the match runs. Based on TitanRPG's `RPGPickupSpawner`, rewritten
as a standalone, package-agnostic component.

- Package: `PickupSpawnerV1.u`
- Mutator class: `PickupSpawnerV1.Mut_PickupSpawner` (extends `Mutator`)
- Spawner class: `PickupSpawnerV1.MapPickupSpawner` (extends `Info`)
- Config: `System\PickupSpawnerV1.ini`

## Features

- Pickup classes are configured by name (`Package.Class`) and resolved with
  `DynamicLoadObject`, so pickups from any package loaded on the server work
  (stock UT2004, Ballistic, TitanRPG, `RandomWeaponPickupV1`, ...) with no
  compile dependency.
- Optional per-entry weights for uneven odds.
- Pickups are placed on navigation points (path nodes by default) and dropped
  onto the world floor under them, never floating in the air - safe on jump
  spots and lift centres.
- Never spawns on top of an existing pickup.
- Optional lifetime so the map does not slowly fill up with loot.
- Optional in-place respawn (normal map behaviour) or relocate-on-pickup.
- Optional weapon hoarding: a player who already owns one of the spawned
  weapons can still take the pickup and receive ammo for it.
- Admin console commands for quick testing.

## Using it

Add the mutator to the game:

```
?Mutator=PickupSpawnerV1.Mut_PickupSpawner
```

or in the server ini under `[Engine.GameInfo]`:

```ini
Mutator=PickupSpawnerV1.Mut_PickupSpawner
```

## Console commands

```
mutate pickups help
mutate pickups status        - live pickup / class / spawn point counts
mutate pickups spawn 10      - admin only, spawn 10 pickups right now
mutate pickups clear         - admin only, remove every pickup it created
```

## Configuration

Edit `System\PickupSpawnerV1.ini`:

```ini
[PickupSpawnerV1.Mut_PickupSpawner]
bEnabled=True

[PickupSpawnerV1.MapPickupSpawner]
SpawnInterval=15.0      ; seconds between spawn attempts
MaxPickups=25           ; live pickup cap (0 = no cap), used when the percentage cap is off
bPathnodePercentageSpawning=True ; True = cap is PathnodePercentage of the spawn points
PathnodePercentage=50   ; percent of spawn points that may hold a live pickup
InitialPickups=10       ; placed when the map starts
PickupLifetime=0.0      ; seconds each pickup lives (0 = forever)
bUsePathNodesOnly=True  ; False = every navigation point may be used
bAvoidImmediateRepeat=True
bRespawnInPlace=True    ; False = collected pickup relocates somewhere else
bWeaponHoarding=True    ; players who own the weapon can re-take it for ammo
bLogSpawns=False
bFallingPickups=True    ; newly spawned pickups start with PHYS_Falling and settle when they land

; one line per entry: class name and its relative chance
AvailablePickups=(PickupClassName="XPickups.MiniHealthPack",Chance=1)
AvailablePickups=(PickupClassName="XPickups.HealthPack",Chance=1)
AvailablePickups=(PickupClassName="XPickups.ShieldPack",Chance=1)
AvailablePickups=(PickupClassName="XPickups.AdrenalinePickup",Chance=1)
AvailablePickups=(PickupClassName="XPickups.UDamagePack",Chance=1)
AvailablePickups=(PickupClassName="XWeapons.ShockRiflePickup",Chance=1)
AvailablePickups=(PickupClassName="XWeapons.FlakCannonPickup",Chance=1)
AvailablePickups=(PickupClassName="XWeapons.MinigunPickup",Chance=1)
```

Notes:

- Config arrays use one repeated key line per entry, not `[index]`.
- `Chance` is relative: an entry with Chance=10 is ten times as likely as one
  with Chance=1. If every Chance is zero, every entry has equal odds.
- An invalid class name is skipped and logged; it never breaks the spawner.
- If a map has no path nodes at all, the spawner falls back to every
  navigation point automatically.

## Weapon hoarding

With `bWeaponHoarding=True` (default), a player who already carries a weapon
from the list can still take that weapon's pickup. They receive the pickup's
ammo amount, added to the weapon they already have and clamped to its maximum
- no second weapon object ends up in their inventory.

With `bWeaponHoarding=False`, a player who already owns the weapon is refused
entirely, which is stock UT2004 weapon-stay behaviour.

A player who is already at maximum ammo for that weapon still consumes the
pickup but gains nothing, exactly like a non-weapon-stay server; the pickup
then respawns on its normal timer.

Mechanically, stock UT2004 blocks the touch at the pickup-query stage while
the spawner's pickups still have their "weapon stay" flag, so no ammo is ever
granted. Clearing that flag puts the pickup back onto the standard path, where
`Weapon.GiveTo()` hands the ammo to the weapon already carried. The side
effect is that hoarded weapon pickups are consumed when taken (respawning on
their own timer, or replaced elsewhere when `bRespawnInPlace=False`) instead
of staying on the floor forever.

## Online play

`bAddToServerPackages=True`, so the package is added to `ServerPackages`
automatically when the mutator loads. Clients still need the file available
(either the redirect, or uploaded before they join).

## Rebuilding

Source lives in `<UT2004>\PickupSpawnerV1\Classes\`. The package is listed in
`System\UT2004_make.ini` as `EditPackages=PickupSpawnerV1`.

From the `System` folder:

```
ucc make -ini=UT2004_make.ini
```

Delete `System\PickupSpawnerV1.u` first to force a rebuild (`ucc` skips
packages whose `.u` already exists in a search path).
