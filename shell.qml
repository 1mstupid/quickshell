//@ pragma UseQApplication

import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick
import "./services"
import "./widgets/app_launcher"
import "./widgets/bar"
import "./widgets/bar/media"
import "./widgets/clipboard"
import "./widgets/clock"
import "./widgets/drawer"
import "./widgets/frame"
import "./widgets/notify"
import "./widgets/record"
import "./widgets/layout"
import "./widgets/ophelia"
import "./widgets/lyrics"
import "./widgets/metrics"
import "./widgets/quota"
import "./widgets/lock"
import "./widgets/power_menu"
import "./widgets/progress"
import "./widgets/settings"
import "./widgets/study"
import "./widgets/usage"
import "./widgets/wallpaper"
import "./widgets/colorscheme"
import "./widgets/share"
import "./widgets/tray"
import "./widgets/music"
import "./widgets/planner"
import "./widgets/rss"
import "./widgets/osd"
import "./widgets/overview"
import "./widgets/screenshot"

ShellRoot {



    PowerMenu {}

    Drawer {}

    WallpaperPicker {}

    ColorschemePicker {}

    AppLauncher {}

    ClipboardPanel {}

    SharePanel {}

    TrayPanel {}

    MusicPanel {}

    PlannerPanel {}

    RssPanel {}

    NotifyStack {}

    NotifyPanel {}

    RecordPanel {}

    EdgeOsd {}

    SettingsWindow {}


    MediaWidget {}

    LyricsWidget {}

    Usage {}

    StudyWidget {}

    ProgressWidget {}

    MetricsWidget {}

    QuotaWidget {}

    ClockWidget {}

    // one per image frame added in the layout edit mode
    Variants {
        model: WidgetLayout.frames

        ImageFrame {}
    }

    LayoutEditor {}

    Screenshot {}

    OpheliaPanel {}

    OverviewPanel {}

    Lock {}

    Variants {
        model: Quickshell.screens

        Bar {}
    }

    property var notifications: Notifications.notifications
    // referenced so singletons start with the shell
    property var sleepReminder: SleepReminder
    property var hyprOverrides: HyprOverrides
}
