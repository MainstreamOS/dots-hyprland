import QtQuick
import qs.services.core
import qs.modules.common
import qs.modules.common.widgets

// Offered by both the Bar and the Quick page. Placed through the shared rule, which carries
// a Hug dock across to face the bar; the sides are dimmed for the Island and a Hug dock.
ConfigSelectionArray {
    // Bit 1 is the bottom (or right) edge, bit 2 a vertical bar.
    currentValue: (Config.options.bar.bottom ? 1 : 0) | (Config.options.bar.vertical ? 2 : 0)
    onSelected: newValue => Appearance.sizes.placeBar((newValue & 1) !== 0, (newValue & 2) !== 0)
    options: [
        { displayName: Translation.tr("Top"), icon: "arrow_upward", value: 0 },
        { displayName: Translation.tr("Left"), icon: "arrow_back", value: 2 },
        { displayName: Translation.tr("Bottom"), icon: "arrow_downward", value: 1 },
        { displayName: Translation.tr("Right"), icon: "arrow_forward", value: 3 }
    ].map(option => Object.assign({ enabled: (option.value & 2) === 0
        || (!Appearance.sizes.barIsIsland && Appearance.sizes.barSidesAllowed) }, option))
}
