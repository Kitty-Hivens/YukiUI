pragma Singleton
pragma ComponentBehavior: Bound

import qs.core.services
import qs.core.functions
import QtCore
import QtQuick
import Quickshell

Singleton {
    id: root

    // XDG Dirs, with "file://"
    readonly property string home: StandardPaths.standardLocations(StandardPaths.HomeLocation)[0]
    readonly property string config: StandardPaths.standardLocations(StandardPaths.ConfigLocation)[0]
    readonly property string state: StandardPaths.standardLocations(StandardPaths.StateLocation)[0]
    readonly property string cache: StandardPaths.standardLocations(StandardPaths.CacheLocation)[0]
    readonly property string genericCache: StandardPaths.standardLocations(StandardPaths.GenericCacheLocation)[0]
    readonly property string documents: StandardPaths.standardLocations(StandardPaths.DocumentsLocation)[0]
    readonly property string downloads: StandardPaths.standardLocations(StandardPaths.DownloadLocation)[0]
    readonly property string pictures: StandardPaths.standardLocations(StandardPaths.PicturesLocation)[0]
    readonly property string music: StandardPaths.standardLocations(StandardPaths.MusicLocation)[0]
    readonly property string videos: StandardPaths.standardLocations(StandardPaths.MoviesLocation)[0]

    // Other dirs used by the shell, without "file://"
    property string assetsPath: Quickshell.shellPath("assets")
    property string scriptPath: Quickshell.shellPath("scripts")
    property string favicons: FileUtils.trimFileProtocol(`${Directories.cache}/media/favicons`)
    property string coverArt: FileUtils.trimFileProtocol(`${Directories.cache}/media/coverart`)
    /**
     * Scratch space for work in progress.
     *
     * The runtime directory, not /tmp: what lands here is screen captures,
     * clipboard images, and the body of every request sent to a model. /tmp is
     * readable by every local user and its names can be taken by any of them;
     * the runtime directory belongs to one. The fallback keeps things working
     * where the variable is not set, and everything below is created private
     * either way.
     */
    // YUKI_RUNTIME_DIR moves it elsewhere, for a second shell beside the
    // session's own, the test bench's: in the same folder it wrote the game
    // guard's state over the session's and emptied its scratch folders.
    readonly property string temp: Quickshell.env("YUKI_RUNTIME_DIR") || `${Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"}/quickshell`
    readonly property string tempMedia: `${Directories.temp}/media`
    property string tempImages: `${Directories.tempMedia}/images`
    property string booruPreviews: FileUtils.trimFileProtocol(`${Directories.cache}/media/boorus`)
    property string booruDownloads: FileUtils.trimFileProtocol(Directories.pictures  + "/homework")
    property string booruDownloadsNsfw: FileUtils.trimFileProtocol(Directories.pictures + "/homework/🌶️")
    property string latexOutput: FileUtils.trimFileProtocol(`${Directories.cache}/media/latex`)
    /** The shell's settings. Shared with the person's own plugins and desktops below. */
    property string shellConfig: FileUtils.trimFileProtocol(`${Directories.config}/yuki`)
    /** Where the shell YukiUI grew out of kept them, moved from on the first run that finds it. */
    property string legacyShellConfig: FileUtils.trimFileProtocol(`${Directories.config}/illogical-impulse`)
    property string configMoveScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/config/move-config-dir.sh`)
    /**
     * The person's own half of the shell root, in the same folder as the settings.
     *
     * The tree the shell itself is read from belongs to whatever installed it: a
     * copy of it is kept in step with the repository, so it removes whatever the
     * repository does not carry, and where the shell arrives from a store it
     * cannot be written to at all. Neither is a place to keep a plugin or a
     * desktop somebody added, so those live here instead.
     *
     * See [Plugins] and [Environments], which look in both.
     */
    property string userShellRoot: Directories.shellConfig
    property string userPlugins: `${Directories.userShellRoot}/plugins`
    property string userEnvironments: `${Directories.userShellRoot}/environments`
    property string shellConfigName: "config.json"
    property string shellConfigPath: `${Directories.shellConfig}/${Directories.shellConfigName}`
	property string todoPath: FileUtils.trimFileProtocol(`${Directories.state}/user/todo.json`)
	property string notesPath: FileUtils.trimFileProtocol(`${Directories.state}/user/notes.txt`)
	property string conflictCachePath: FileUtils.trimFileProtocol(`${Directories.cache}/conflict-killer`)
    property string notificationsPath: FileUtils.trimFileProtocol(`${Directories.cache}/notifications/notifications.json`)
    property string generatedMaterialThemePath: FileUtils.trimFileProtocol(`${Directories.state}/user/generated/colors.json`)
    property string generatedWallpaperCategoryPath: FileUtils.trimFileProtocol(`${Directories.state}/user/generated/wallpaper/category.txt`)
    property string screenshotTemp: `${Directories.tempMedia}/screenshot`
    property string wallpaperSwitchScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/colors/switchwall.sh`)
    property string defaultAiPrompts: Quickshell.shellPath("defaults/ai/prompts")
    property string userAiPrompts: FileUtils.trimFileProtocol(`${Directories.shellConfig}/ai/prompts`)
    property string userActions: FileUtils.trimFileProtocol(`${Directories.shellConfig}/actions`)
    property string aiChats: FileUtils.trimFileProtocol(`${Directories.state}/user/ai/chats`)
    property string aiTranslationScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/ai/gemini-translate.sh`)
    property string recordScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/videos/record.sh`)
    property string clipboardOfferScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/clipboard/offer.sh`)
    property string clipboardPictureScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/clipboard/picture.sh`)
    property string clipboardPasteScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/clipboard/paste.sh`)
    property string lensSearchScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/images/lens-search.sh`)
    property string videoWallpaperPowerScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/wallpaper/video-power.sh`)
    property string userAvatarPathAccountsService: FileUtils.trimFileProtocol(`/var/lib/AccountsService/icons/${SystemInfo.username}`)
    property string userAvatarPathRicersAndWeirdSystems: FileUtils.trimFileProtocol(`${Directories.home}/.face`)
    property string userAvatarPathRicersAndWeirdSystems2: FileUtils.trimFileProtocol(`${Directories.home}/.face.icon`)
    /**
     * Empties a scratch folder by making it again, private when a mode is given.
     * The path goes in as an argument: spliced between quotes into the script,
     * a path holding a quote would cut the rm short and run what followed.
     */
    function freshDirectory(path: string, mode: string) {
        Quickshell.execDetached(["bash", "-c", 'rm -rf -- "$1"; if [ -n "$2" ]; then mkdir -p -m "$2" -- "$1"; else mkdir -p -- "$1"; fi',
            "fresh-directory", path, mode ?? ""]);
    }

    // Cleanup on init
    Component.onCompleted: {
        Quickshell.execDetached(["mkdir", "-p", `${shellConfig}`])
        // Made here rather than left to whoever first drops something in, so the
        // folder models watching them have something to watch from the start.
        Quickshell.execDetached(["mkdir", "-p", `${userPlugins}`])
        Quickshell.execDetached(["mkdir", "-p", `${userEnvironments}`])
        Quickshell.execDetached(["mkdir", "-p", `${favicons}`])
        root.freshDirectory(coverArt, "")
        root.freshDirectory(booruPreviews, "")
        root.freshDirectory(latexOutput, "")
        Quickshell.execDetached(["mkdir", "-p", `${aiChats}`])
        Quickshell.execDetached(["mkdir", "-p", `${userActions}`])
        Quickshell.execDetached(["rm", "-rf", `${tempImages}`])
        // Screen captures were the one scratch directory nobody cleared, so they
        // outlived the session that took them. Created private, like the rest of
        // this space, in case it ever falls back to somewhere shared.
        root.freshDirectory(screenshotTemp, "700")
        // Made here rather than by whoever writes into them first, so a request
        // or a capture never fails on a directory that does not exist yet.
        Quickshell.execDetached(["mkdir", "-p", "-m", "700", `${temp}/ai`])
        Quickshell.execDetached(["mkdir", "-p", "-m", "700", `${temp}/brightness/antiflashbang`])
    }
}
