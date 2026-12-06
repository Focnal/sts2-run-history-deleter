using System.Reflection;
using HarmonyLib;
using MegaCrit.Sts2.Core.Logging;
using MegaCrit.Sts2.Core.Modding;

namespace Mono.Sts2.HistoryDeleter;

/// <summary>
/// Mod entry point. The game calls <see cref="Initialize"/> through <see cref="ModInitializerAttribute"/>.
///
/// No framework dependency is needed: Harmony ships with the game (<c>0Harmony.dll</c>) and the logger
/// used here is the game's own <see cref="Logger"/>.
/// </summary>
[ModInitializer(nameof(Initialize))]
public static class Entry
{
    public const string ModId = "HistoryDeleter";

    public static Logger Logger { get; private set; } = null!;

    public static void Initialize()
    {
        Logger = new Logger(ModId, LogType.Generic);
        Logger.Info("initializing");

        if (!RunHistoryAccess.IsAvailable)
        {
            Logger.Error(
                "run history internals were not found; the game build probably changed. Mod stays idle.");
            return;
        }

        try
        {
            var harmony = new Harmony(ModId);
            harmony.PatchAll(Assembly.GetExecutingAssembly());
            Logger.Info($"patched {harmony.GetPatchedMethods().Count()} method(s)");
        }
        catch (Exception ex)
        {
            // A missing target must not take the whole game down; the button simply will not appear.
            Logger.Error($"patch application failed: {ex.GetBaseException().Message}");
        }

        Logger.Info("ready");
    }
}
