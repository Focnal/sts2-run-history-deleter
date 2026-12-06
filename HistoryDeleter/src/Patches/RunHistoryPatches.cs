using HarmonyLib;
using MegaCrit.Sts2.Core.Nodes.Screens.RunHistoryScreen;
using Mono.Sts2.HistoryDeleter.Ui;

namespace Mono.Sts2.HistoryDeleter.Patches;

/// <summary>
/// Adds the delete button once the vanilla screen has bound all of its nodes.
/// </summary>
[HarmonyPatch(typeof(NRunHistory), "_Ready")]
internal static class RunHistoryReadyPatch
{
    /// <summary>Skip quietly when the target disappears in a future game build.</summary>
    private static bool Prepare()
    {
        return AccessTools.Method(typeof(NRunHistory), "_Ready") != null;
    }

    private static void Postfix(NRunHistory __instance)
    {
        DeleteRunButton.Install(__instance);
    }
}

/// <summary>
/// Resets the button state whenever the screen is opened again (instances can be reused).
/// </summary>
[HarmonyPatch(typeof(NRunHistory), "OnSubmenuOpened")]
internal static class RunHistoryOpenedPatch
{
    private static bool Prepare()
    {
        return AccessTools.Method(typeof(NRunHistory), "OnSubmenuOpened") != null;
    }

    private static void Postfix(NRunHistory __instance)
    {
        DeleteRunButton.ResetVisual(__instance);
    }
}
