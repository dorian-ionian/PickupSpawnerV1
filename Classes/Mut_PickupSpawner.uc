//=============================================================================
// Mut_PickupSpawner
//
// Mutator shell around MapPickupSpawner. It creates the spawner and exposes a
// few console commands:
//
//   mutate pickups              - show the command list
//   mutate pickups status       - live pickup / class / spawn point counts
//   mutate pickups spawn [n]    - (admin) spawn n pickups right now
//   mutate pickups clear        - (admin) remove every pickup this mutator made
//
// Usage:
//   ?Mutator=PickupSpawnerV1.Mut_PickupSpawner
// or add the class to the server ini under [Engine.GameInfo] Mutator=
//
// Config: System\PickupSpawnerV1.ini  [PickupSpawnerV1.Mut_PickupSpawner]
//=============================================================================
class Mut_PickupSpawner extends Mutator
    config(PickupSpawnerV1);

var() config bool bEnabled;     // master switch

var MapPickupSpawner Spawner;

//-----------------------------------------------------------------------------
event PostBeginPlay()
{
    Super.PostBeginPlay();

    // Mutators only exist on the server, but be explicit.
    if (Level.NetMode == NM_Client)
        return;

    if (!bEnabled)
    {
        Log("disabled (bEnabled=False)", 'PickupSpawner');
        return;
    }

    Spawner = Spawn(class'MapPickupSpawner', Self);
    if (Spawner == None)
        Log("could not create MapPickupSpawner", 'PickupSpawner');
}

//-----------------------------------------------------------------------------
function Mutate(string MutateString, PlayerController Sender)
{
    local string Cmd, Rest;

    if (Sender != None)
    {
        Cmd = Caps(FirstWord(MutateString));
        Rest = RestWords(MutateString);

        if (Cmd == "PICKUPS" || Cmd == "PICKUPSPAWNER" || Cmd == "PSPAWN")
        {
            HandleCommand(Caps(FirstWord(Rest)), RestWords(Rest), Sender);
            return;
        }
    }

    Super.Mutate(MutateString, Sender);
}

//-----------------------------------------------------------------------------
function HandleCommand(string Cmd, string Rest, PlayerController Sender)
{
    local int Count;

    if (Cmd == "" || Cmd == "HELP")
    {
        Sender.ClientMessage("Pickups: mutate pickups status | spawn [n] | clear");
        return;
    }

    if (Cmd == "STATUS")
    {
        if (Spawner == None || Spawner.bDeleteMe)
            Sender.ClientMessage("Pickups: spawner is not active.");
        else
            Sender.ClientMessage(Spawner.GetStatusString());

        return;
    }

    // Everything below changes the game, so it is admin only.
    if (Sender.PlayerReplicationInfo == None || !Sender.PlayerReplicationInfo.bAdmin)
    {
        Sender.ClientMessage("Pickups: '" $ Cmd $ "' requires admin rights.");
        return;
    }

    if (Cmd == "SPAWN")
    {
        if (Spawner == None || Spawner.bDeleteMe)
        {
            Sender.ClientMessage("Pickups: spawner is not active.");
            return;
        }

        Count = int(Rest);
        if (Count <= 0)
            Count = 1;

        Count = Spawner.SpawnNow(Count);
        Sender.ClientMessage("Pickups: spawned " $ string(Count) $ " pickup(s).");
        return;
    }

    if (Cmd == "CLEAR")
    {
        if (Spawner == None || Spawner.bDeleteMe)
        {
            Sender.ClientMessage("Pickups: spawner is not active.");
            return;
        }

        Count = Spawner.ClearSpawned();
        Sender.ClientMessage("Pickups: removed " $ string(Count) $ " pickup(s).");
        return;
    }

    Sender.ClientMessage("Pickups: unknown command '" $ Cmd $ "'. Try 'mutate pickups help'.");
}

//-----------------------------------------------------------------------------
// String helpers
//-----------------------------------------------------------------------------
function string FirstWord(string S)
{
    local int i;

    S = TrimStr(S);
    i = InStr(S, " ");
    if (i == -1)
        return S;

    return Left(S, i);
}

function string RestWords(string S)
{
    local int i;

    S = TrimStr(S);
    i = InStr(S, " ");
    if (i == -1)
        return "";

    return TrimStr(Mid(S, i + 1));
}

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
    bEnabled=True
    bAddToServerPackages=True
    GroupName="PickupSpawnerV1"
    FriendlyName="Pickup Spawner"
    Description="Scatters pickups around the map and keeps topping it up during play."
}
