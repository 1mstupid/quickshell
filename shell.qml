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
import "./widgets/focus_notch"
import "./widgets/frame"
import "./widgets/notify"
import "./widgets/habits"
import "./widgets/journal"
import "./widgets/layout"
import "./widgets/luma"
import "./widgets/lyrics"
import "./widgets/metrics"
import "./widgets/quota"
import "./widgets/lock"
import "./widgets/power_menu"
import "./widgets/progress"
import "./widgets/settings"
import "./widgets/study"
import "./widgets/todo"
import "./widgets/usage"
import "./widgets/wallpaper"
import "./widgets/colorscheme"
import "./widgets/share"
import "./widgets/tray"
import "./widgets/music"
import "./widgets/osd"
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

    NotifyStack {}

    EdgeOsd {}

    SettingsWindow {}


    MediaWidget {}

    LyricsWidget {}

    Usage {}

    FocusWidget {}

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

    TodoWidget {}

    HabitsWidget {}

    JournalWidget {}

    LayoutEditor {}

    Screenshot {}

    LumaPanel {}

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
