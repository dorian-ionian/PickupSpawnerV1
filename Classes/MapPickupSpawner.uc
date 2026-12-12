//=============================================================================
// MapPickupSpawner
//
// Scatters pickups around the map and keeps topping the map up while the
// match runs.
//
// Based on TitanRPG's RPGPickupSpawner, rewritten as a standalone, package
// agnostic component:
//
//  * pickup classes are configured by name ("Package.Class") and resolved
//    with DynamicLoadObject, so pickups from any package loaded on the server
//    (stock UT2004, Ballistic, TitanRPG, RandomWeaponPickupV1, ...) can be
//    used without this package compiling against them;
//  * optional per-entry weights;
//  * pickups are placed on the floor under a navigation point, never floating
//    in the air (safe on jump spots / lift centres);
//  * optional lifetime so the map does not slowly fill up with loot.
//
// Spawned by PickupSpawnerV1.Mut_PickupSpawner.
// Config: System\PickupSpawnerV1.ini  [PickupSpawnerV1.MapPickupSpawner]
//=============================================================================
class MapPickupSpawner extends Info
    config(PickupSpawnerV1);

// One config entry per pickup: "Package.Class" plus its relative chance.
struct PickupChance
{
    var string PickupClassName;
    var int Chance;
};

struct SpawnablePickup
{
    var class<Pickup> PickupClass;
    var int Weight;
};

//-----------------------------------------------------------------------------
// Configuration

var() config float         SpawnInterval;       // seconds between spawn attempts
var() config int           MaxPickups;          // live pickup cap (0 = no cap)
var() config bool          bPathnodePercentageSpawning; // if true, the cap is PathnodePercentage of the spawn points and MaxPickups is ignored
var() config int           PathnodePercentage;  // percent of spawn points that may hold a live pickup
var() config int           InitialPickups;      // spawned when the map starts
var() config float         PickupLifetime;      // seconds each pickup lives (0 = forever)
var() config bool          bUsePathNodesOnly;   // path nodes only (safest)
var() config bool          bAvoidImmediateRepeat;// never pick the same class twice in a row
var() config bool          bRespawnInPlace;     // collected pickup returns to its spot
var() config bool          bWeaponHoarding;     // weapon pickups can be re-taken for ammo
var() config bool          bLogSpawns;          // log every spawned pickup
var() config bool          bFallingPickups;     // newly spawned pickups start with PHYS_Falling

var() config array<PickupChance> AvailablePickups; // pickups to spawn, each with a Chance

//-----------------------------------------------------------------------------
// Runtime state

var array<SpawnablePickup> Spawnables;          // resolved pickup classes
var int TotalWeight;
var int LastIndex;

var array<NavigationPoint> SpawnNodes;          // where pickups may appear
var array<Pickup> SpawnedPickups;               // what this spawner put down

var bool bInitialized;
var int InitAttempts;

//-----------------------------------------------------------------------------
// Startup
//
// The spawner is created by the mutator very early in level startup, so the
// navigation point list may not be usable yet. Retry once a second for a
// while instead of silently spawning nothing.
//-----------------------------------------------------------------------------
event PostBeginPlay()
{
    Super.PostBeginPlay();

    // The mutator only exists on the server, but be explicit: clients must
    // never spawn pickups.
    if (Level.NetMode == NM_Client)
        return;

    if (BuildSpawnableList() == 0)
    {
        Warn("no valid pickup classes configured - pickup spawning disabled");
        Destroy();
        return;
    }

    Log("starting with " $ string(Spawnables.Length) $ " pickup class(es)", 'PickupSpawner');
    SetTimer(1.0, false);
}

function Timer()
{
    if (!bInitialized)
    {
        if (!Initialize())
        {
            InitAttempts = InitAttempts + 1;
            if (InitAttempts < 30)
            {
                SetTimer(1.0, false);
                return;
            }

            Warn("no usable spawn points found - pickup spawning disabled");
            Destroy();
            return;
        }
    }

    PruneSpawned();

    if (GetPickupCap() > 0 && SpawnedPickups.Length >= GetPickupCap())
        return;

    SpawnOne();
}

function bool Initialize()
{
    local int i;

    if (CollectSpawnNodes() == 0)
        return false;

    bInitialized = true;

    Log("ready: " $ string(SpawnNodes.Length) $ " spawn point(s), " $
        string(InitialPickups) $ " initial pickup(s), then one every " $
        string(SpawnInterval) $ "s (cap " $ string(GetPickupCap()) $ ")", 'PickupSpawner');

    for (i = 0; i < InitialPickups; i++)
    {
        if (GetPickupCap() > 0 && SpawnedPickups.Length >= GetPickupCap())
            break;

        SpawnOne();
    }

    if (SpawnInterval > 0.0)
        SetTimer(SpawnInterval, true);

    return true;
}

//-----------------------------------------------------------------------------
// Live pickup cap. With bPathnodePercentageSpawning the cap is a percentage
// of the spawn points (at least 1); otherwise it is MaxPickups (0 = no cap).
//-----------------------------------------------------------------------------
function int GetPickupCap()
{
    if (!bPathnodePercentageSpawning)
        return MaxPickups;

    if (SpawnNodes.Length == 0)
        return 0;

    return Max(1, SpawnNodes.Length * PathnodePercentage / 100);
}

//-----------------------------------------------------------------------------
// Builds SpawnNodes from the map's navigation points.
//-----------------------------------------------------------------------------
function int CollectSpawnNodes()
{
    local NavigationPoint N;

    SpawnNodes.Length = 0;

    for (N = Level.NavigationPointList; N != None; N = N.NextNavigationPoint)
    {
        // Flying path nodes have no floor under them, and inventory spots
        // mark pickups that are already in the map.
        if (N.IsA('FlyingPathNode') || N.IsA('InventorySpot'))
            continue;

        if (bUsePathNodesOnly && PathNode(N) == None)
            continue;

        SpawnNodes[SpawnNodes.Length] = N;
    }

    if (SpawnNodes.Length == 0 && bUsePathNodesOnly)
    {
        Warn("map has no path nodes - falling back to every navigation point");
        bUsePathNodesOnly = false;
        return CollectSpawnNodes();
    }

    return SpawnNodes.Length;
}

//-----------------------------------------------------------------------------
// Builds Spawnables/TotalWeight from AvailablePickups.
// Invalid entries are skipped (and logged) instead of breaking the spawner.
//-----------------------------------------------------------------------------
function int BuildSpawnableList()
{
    local int i, Weight;
    local string S;
    local class<Pickup> PC;

    Spawnables.Length = 0;
    TotalWeight = 0;

    for (i = 0; i < AvailablePickups.Length; i++)
    {
        S = TrimStr(AvailablePickups[i].PickupClassName);
        if (S == "")
            continue;

        PC = class<Pickup>(DynamicLoadObject(S, class'Class', true));
        if (PC == None)
        {
            if (InStr(S, ".") == -1)
                Log("'" $ S $ "' is not a full Package.Class name - skipping", 'PickupSpawner');
            else
                Log("could not resolve pickup class '" $ S $ "' - skipping", 'PickupSpawner');
            continue;
        }

        if (!ClassIsChildOf(PC, class'Pickup'))
        {
            Log("'" $ S $ "' is not a Pickup subclass - skipping", 'PickupSpawner');
            continue;
        }

        Weight = AvailablePickups[i].Chance;
        if (Weight < 0)
            Weight = 0;

        Spawnables.Length = Spawnables.Length + 1;
        Spawnables[Spawnables.Length - 1].PickupClass = PC;
        Spawnables[Spawnables.Length - 1].Weight = Weight;
        TotalWeight = TotalWeight + Weight;
    }

    // No weights configured (or all zero): make every entry equally likely.
    if (Spawnables.Length > 0 && TotalWeight <= 0)
    {
        TotalWeight = 0;

        for (i = 0; i < Spawnables.Length; i++)
        {
            Spawnables[i].Weight = 1;
            TotalWeight = TotalWeight + 1;
        }
    }

    return Spawnables.Length;
}

//-----------------------------------------------------------------------------
// Weighted random class pick, optionally avoiding an immediate repeat.
//-----------------------------------------------------------------------------
function int PickRandomIndex()
{
    local int Attempt, i, Roll, Index;

    if (Spawnables.Length == 0 || TotalWeight <= 0)
        return -1;

    Index = -1;

    for (Attempt = 0; Attempt < 8; Attempt++)
    {
        Roll = Rand(TotalWeight);
        Index = -1;

        for (i = 0; i < Spawnables.Length; i++)
        {
            if (Spawnables[i].Weight <= 0)
                continue;

            Roll = Roll - Spawnables[i].Weight;
            if (Roll < 0)
            {
                Index = i;
                break;
            }
        }

        if (Index < 0)
            continue;

        if (!bAvoidImmediateRepeat || Spawnables.Length < 2 || Index != LastIndex)
            break;
    }

    return Index;
}

//-----------------------------------------------------------------------------
// Picks a free navigation point and returns a floor-level spawn location.
//-----------------------------------------------------------------------------
function bool FindSpawnLocation(class<Pickup> ForWhat, out vector SpawnLoc)
{
    local NavigationPoint N;
    local Pickup P;
    local bool bBlocked;
    local float Radius;
    local int Attempt;

    if (SpawnNodes.Length == 0)
        return false;

    Radius = 80.0;
    if (ForWhat != None && ForWhat.default.CollisionRadius > Radius)
        Radius = ForWhat.default.CollisionRadius;

    for (Attempt = 0; Attempt < 25; Attempt++)
    {
        N = SpawnNodes[Rand(SpawnNodes.Length)];
        if (N == None)
            continue;

        // Never stack a pickup on top of one that is already here.
        bBlocked = false;
        foreach N.VisibleCollidingActors(class'Pickup', P, Radius)
            bBlocked = true;

        if (bBlocked)
            continue;

        if (!FindFloor(N.Location, ForWhat, SpawnLoc))
            continue;

        return true;
    }

    return false;
}

//-----------------------------------------------------------------------------
// Drops a point onto the world floor below it, so spawning under a floating
// navigation point (jump spot, lift centre) still lands on solid ground.
//-----------------------------------------------------------------------------
function bool FindFloor(vector From, class<Pickup> ForWhat, out vector SpawnLoc)
{
    local vector HitLoc, HitNorm;
    local float Height;

    // bTraceActors = false: world geometry only, so pawns and other pickups
    // do not confuse the trace.
    if (Trace(HitLoc, HitNorm, From - vect(0,0,300), From + vect(0,0,16), false) == None)
        return false;

    Height = 20.0;
    if (ForWhat != None && ForWhat.default.CollisionHeight > 0.0)
        Height = ForWhat.default.CollisionHeight;

    // A pickup's Location is the centre of its collision cylinder, so lift it
    // by its half height to rest exactly on the floor.
    SpawnLoc = HitLoc + vect(0,0,1) * (Height + 2.0);
    return true;
}

//-----------------------------------------------------------------------------
// Spawns one random pickup. Returns it, or None when nothing could be placed.
//-----------------------------------------------------------------------------
function Pickup SpawnOne()
{
    local int Index;
    local vector Loc;
    local Pickup P;

    Index = PickRandomIndex();
    if (Index < 0)
        return None;

    if (!FindSpawnLocation(Spawnables[Index].PickupClass, Loc))
    {
        if (bLogSpawns)
            Log("no free spawn point for " $ string(Spawnables[Index].PickupClass), 'PickupSpawner');
        return None;
    }

    P = Spawn(Spawnables[Index].PickupClass, Self, , Loc);
    if (P == None)
    {
        Log("failed to spawn " $ string(Spawnables[Index].PickupClass) $
            " at " $ string(Loc), 'PickupSpawner');
        return None;
    }

    LastIndex = Index;

    if (bFallingPickups)
    {
        P.SetPhysics(PHYS_Falling);
        // Level pickups replicate only bHidden changes, so clients would never
        // see the fall. These match what Pickup.InitDroppedPickupFor sets.
        P.bOnlyReplicateHidden = false;
        P.bOnlyDirtyReplication = false;
        P.NetUpdateFrequency = 8;
    }

    if (bWeaponHoarding)
        ApplyWeaponHoarding(P);

    // Match what map pickups do: play the spawn effect and register the item
    // with the navigation graph so bots can find it.
    P.RespawnEffect();
    P.AddToNavigation();

    if (!bRespawnInPlace)
    {
        // A collected pickup is destroyed instead of respawning here; the
        // spawner will place a fresh one somewhere else on its next tick.
        P.RespawnTime = 0.0;
    }

    // bDropped is deliberately NOT set: WeaponPickup.StartSleeping() destroys
    // dropped weapon pickups on pickup, and Pickup.Pickup.BeginState() re-arms
    // an 8 second fade timer every time a dropped pickup respawns.
    if (PickupLifetime > 0.0)
        P.LifeSpan = PickupLifetime;

    SpawnedPickups[SpawnedPickups.Length] = P;

    if (bLogSpawns)
        Log("spawned " $ string(Spawnables[Index].PickupClass) $
            " at " $ string(Loc), 'PickupSpawner');

    return P;
}

//-----------------------------------------------------------------------------
// Lets a player who already owns a weapon take another copy for the ammo.
//
// A weapon pickup is refused *before* Touch() runs: Weapon.HandlePickupQuery()
// answers !AllowRepeatPickup() for a weapon the pawn already carries, and
// AllowRepeatPickup() is false while bWeaponStay is set, so PickupQuery()
// denies the touch and no ammo ever changes hands.
//
// Clearing bWeaponStay lets the touch through. Weapon.GiveTo() then finds the
// weapon the player already carries, calls GiveAmmo() on it with this
// pickup's AmmoAmount (clamped to the weapon's MaxAmmo) and destroys the
// duplicate, so the player gains ammo instead of a second weapon object.
//
// WeaponPickup.PostBeginPlay() has already run SetWeaponStay() by the time
// this is called, so the value written here sticks.
//-----------------------------------------------------------------------------
function bool ApplyWeaponHoarding(Pickup P)
{
    local WeaponPickup WP;

    WP = WeaponPickup(P);
    if (WP == None)
        return false;

    WP.bWeaponStay = False;
    return true;
}

//-----------------------------------------------------------------------------
// Spawns Count pickups immediately (used by "mutate pickups spawn").
//-----------------------------------------------------------------------------
function int SpawnNow(int Count)
{
    local int i, Made;

    if (!bInitialized && !Initialize())
    {
        Log("cannot spawn now - no usable spawn points yet", 'PickupSpawner');
        return 0;
    }

    for (i = 0; i < Count; i++)
    {
        if (GetPickupCap() > 0 && SpawnedPickups.Length >= GetPickupCap())
            break;

        if (SpawnOne() != None)
            Made = Made + 1;
    }

    return Made;
}

//-----------------------------------------------------------------------------
// Drops references to pickups that were collected/removed by the engine.
//-----------------------------------------------------------------------------
function int PruneSpawned()
{
    local int i;

    for (i = 0; i < SpawnedPickups.Length; i++)
    {
        if (SpawnedPickups[i] == None || SpawnedPickups[i].bDeleteMe)
        {
            SpawnedPickups.Remove(i, 1);
            i = i - 1;
        }
    }

    return SpawnedPickups.Length;
}

//-----------------------------------------------------------------------------
// Destroys every pickup this spawner created.
//-----------------------------------------------------------------------------
function int ClearSpawned()
{
    local int i, Count;

    for (i = 0; i < SpawnedPickups.Length; i++)
    {
        if (SpawnedPickups[i] != None && !SpawnedPickups[i].bDeleteMe)
        {
            SpawnedPickups[i].Destroy();
            Count = Count + 1;
        }
    }

    SpawnedPickups.Length = 0;
    return Count;
}

//-----------------------------------------------------------------------------
// One-line summary for "mutate pickups status".
//-----------------------------------------------------------------------------
function string GetStatusString()
{
    PruneSpawned();

    return "Pickups: " $ string(SpawnedPickups.Length) $ "/" $ string(GetPickupCap()) $
           " live, " $ string(Spawnables.Length) $ " class(es), " $
           string(SpawnNodes.Length) $ " spawn point(s), every " $
           string(int(SpawnInterval)) $ "s" $
           ", lifetime " $ string(int(PickupLifetime)) $ "s" $
           ", hoarding " $ BoolWord(bWeaponHoarding);
}

//-----------------------------------------------------------------------------
// "on"/"off" for status messages (no ternary operator in UnrealScript).
//-----------------------------------------------------------------------------
function string BoolWord(bool B)
{
    if (B)
        return "on";

    return "off";
}

//-----------------------------------------------------------------------------
// Helpers
//-----------------------------------------------------------------------------
function string TrimStr(string S)
{
    while (Len(S) > 0 && Left(S, 1) == " ")
        S = Mid(S, 1);

    while (Len(S) > 0 && Right(S, 1) == " ")
        S = Left(S, Len(S) - 1);

    return S;
}

defaultproperties
{
    SpawnInterval=15.0
    MaxPickups=25
    InitialPickups=10
    PickupLifetime=0.0
    bPathnodePercentageSpawning=True
    PathnodePercentage=50
    bUsePathNodesOnly=True
    bAvoidImmediateRepeat=True
    bRespawnInPlace=True
    bWeaponHoarding=True
    bFallingPickups=True
    bLogSpawns=False
    LastIndex=-1

    // Used only when no ini file is present. The shipped ini repeats these.
    AvailablePickups(0)=(PickupClassName="XPickups.MiniHealthPack",Chance=1)
    AvailablePickups(1)=(PickupClassName="XPickups.HealthPack",Chance=1)
    AvailablePickups(2)=(PickupClassName="XPickups.ShieldPack",Chance=1)
    AvailablePickups(3)=(PickupClassName="XPickups.AdrenalinePickup",Chance=1)
}
