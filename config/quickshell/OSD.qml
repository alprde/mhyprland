import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

// macOS tarzı ses/parlaklık göstergesi (HUD). `tahoe-osd` betiği IPC ile tetikler:
//   qs -c tahoe ipc call osd display <vol|bri|tp> <0-100> <muted:true|false>   (tp: dokunmatik yüzey, muted = kapalı)
Scope {
    id: root
    property string kind: "vol"
    property int value: 0
    property bool muted: false
    property string title: ""
    readonly property bool isMedia: ["play", "pause", "next", "prev"].indexOf(kind) >= 0

    IpcHandler {
        target: "osd"
        function display(k: string, v: int, m: bool): void {
            root.kind = k; root.value = Math.max(0, Math.min(100, v)); root.muted = m
            root.reveal()
        }
        // oynatıcı göstergesi: state = play|pause|next|prev, title = parça adı
        function media(state: string, title: string): void {
            root.kind = state; root.title = title.trim(); root.muted = false
            root.reveal()
        }
    }
    // gösterge, tuşa basıldığı anda odakta olan (üzerinde çalışılan) ekranda çıkar
    function reveal() {
        const focused = Hyprland.focusedMonitor
        const target = focused ? Quickshell.screens.find(s => s.name === focused.name) : null
        if (target && win.screen !== target) win.screen = target
        hide.restart()
        win.shown = true
    }
    Timer { id: hide; interval: 1400; onTriggered: win.shown = false }

    PanelWindow {
        id: win
        property bool shown: false
        screen: Quickshell.screens[0]
        anchors.bottom: true
        margins.bottom: 110
        implicitWidth: 200; implicitHeight: 200
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        visible: shown || card.opacity > 0.01
        WlrLayershell.namespace: "tahoe-osd"
        // Tıklamalar altındaki pencereye geçsin
        mask: Region {}

        Rectangle {
            id: card
            anchors.fill: parent
            radius: 28
            color: Theme.menuBg
            border.color: Theme.menuBorder; border.width: 1
            opacity: win.shown ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 180 } }

            // Simge: Canvas ile çizilir (font glifleri eksik/yanlış çıkıyordu)
            Canvas {
                id: icon
                width: 72; height: 72
                anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 34 }
                property string kind: root.kind
                property int level: root.muted ? 0 : root.value
                property bool off: root.muted
                property color col: Theme.fg
                onKindChanged: requestPaint(); onOffChanged: requestPaint(); onLevelChanged: requestPaint(); onColChanged: requestPaint()
                onPaint: {
                    const c = getContext("2d"); c.reset()
                    c.strokeStyle = col; c.fillStyle = col; c.lineWidth = 5; c.lineCap = "round"; c.lineJoin = "round"
                    if (kind === "bri") {
                        // Güneş: dolu daire + 8 ışın
                        c.beginPath(); c.arc(36, 36, 11, 0, 2 * Math.PI); c.fill()
                        for (let i = 0; i < 8; i++) {
                            const a = i * Math.PI / 4
                            c.beginPath(); c.moveTo(36 + Math.cos(a) * 21, 36 + Math.sin(a) * 21)
                            c.lineTo(36 + Math.cos(a) * 29, 36 + Math.sin(a) * 29); c.stroke()
                        }
                    } else if (kind === "play" || kind === "pause" || kind === "next" || kind === "prev") {
                        // üçgen: x'ten başlayan, w genişliğinde, sağa bakan
                        const tri = (x, w) => { c.beginPath(); c.moveTo(x, 17); c.lineTo(x + w, 36); c.lineTo(x, 55); c.closePath(); c.fill(); c.stroke() }
                        if (kind === "play") tri(20, 38)
                        else if (kind === "pause") { c.fillRect(20, 15, 11, 42); c.fillRect(41, 15, 11, 42) }
                        else {
                            // sonraki: iki üçgen + çubuk; önceki aynısının aynadaki hali
                            if (kind === "prev") { c.translate(72, 0); c.scale(-1, 1) }
                            tri(8, 24); tri(33, 24); c.fillRect(60, 15, 5, 42)
                        }
                    } else if (kind === "tp") {
                        // Dokunmatik yüzey: yuvarlak köşeli çerçeve ve tuş çizgisi; kapalıyken üstünde eğik çizgi
                        c.beginPath(); c.roundedRect(10, 16, 52, 40, 8, 8); c.stroke()
                        c.beginPath(); c.moveTo(10, 44); c.lineTo(62, 44); c.moveTo(36, 44); c.lineTo(36, 56); c.stroke()
                        if (off) { c.beginPath(); c.moveTo(12, 64); c.lineTo(60, 8); c.stroke() }
                    } else {
                        // Hoparlör gövdesi
                        c.beginPath(); c.moveTo(8, 28); c.lineTo(20, 28); c.lineTo(34, 16); c.lineTo(34, 56); c.lineTo(20, 44); c.lineTo(8, 44); c.closePath(); c.fill()
                        if (level === 0) {
                            // Sessiz: çarpı
                            c.beginPath(); c.moveTo(46, 29); c.lineTo(62, 43); c.moveTo(62, 29); c.lineTo(46, 43); c.stroke()
                        } else {
                            // Ses dalgaları (seviyeye göre 1-3 yay)
                            const n = level < 34 ? 1 : level < 67 ? 2 : 3
                            for (let i = 1; i <= n; i++) {
                                c.beginPath(); c.arc(34, 36, 6 + i * 8, -0.8, 0.8); c.stroke()
                            }
                        }
                    }
                }
            }
            // parça adı (web sayfalarından gelir: biçimlendirme olarak yorumlanmaz)
            Text {
                visible: root.isMedia
                anchors { left: parent.left; right: parent.right; margins: 18; bottom: parent.bottom; bottomMargin: 24 }
                text: root.title
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                maximumLineCount: 2
                wrapMode: Text.Wrap
                color: Theme.fg
                font.pixelSize: 14
            }
            Text {
                visible: root.kind === "tp"
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 26 }
                text: root.muted ? "Kapalı" : "Açık"
                color: Theme.fg
                font.pixelSize: 16
            }
            // 16 parçalı seviye çubuğu
            Row {
                visible: root.kind === "vol" || root.kind === "bri"
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 30 }
                spacing: 2
                Repeater {
                    model: 16
                    Rectangle {
                        width: 7; height: 8; radius: 1
                        readonly property bool on: !(root.muted && root.kind === "vol") && index < Math.round(root.value / 100 * 16)
                        color: on ? Theme.fg : Theme.fgDim
                        opacity: on ? 1 : 0.5
                    }
                }
            }
        }
    }
}
