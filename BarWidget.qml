import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Redraws every widget on its bar surface through contrast.frag, and shows an icon on hover that sets the threshold.
BarWidget {
  id: root
  moduleName: "io.github.scrambletoolsdev.bar-contrast"
  implicitWidth: vertical ? button.implicitWidth : (revealed ? button.implicitWidth : 0)
  implicitHeight: vertical ? (revealed ? button.implicitHeight : 0) : button.implicitHeight

  readonly property bool previewMode: moduleName === "preview"
  readonly property real savedThreshold: numberSetting("threshold", 3, 1, 21)
  // The slider's value until shell.json has it.
  property real pendingThreshold: NaN
  property bool saveQueued: false
  readonly property real threshold: isNaN(pendingThreshold) ? savedThreshold : pendingThreshold
  onSavedThresholdChanged: if (Math.abs(savedThreshold - pendingThreshold) < 0.001 && !saveProc.running) clearPending()
  readonly property real blurRadius: numberSetting("blur", 2, 0, 16)

  // Also marks the layer as taken by an instance of this widget.
  readonly property string samplerName: "barContrastSource"
  readonly property string backgroundLink: Quickshell.env("HOME") + "/.local/state/omarchy/current/background"
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme"
  readonly property string runtimeDir: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/omarchy-bar-contrast"
  // Qt caches shaders by URL for the life of the shell, so each instance asks for its own.
  readonly property string shaderUrl: Qt.resolvedUrl("contrast.frag.qsb") + "?instance=" + Date.now()
  readonly property string stripScript: decodeURIComponent(String(Qt.resolvedUrl("strip.sh")).replace(/^file:\/\//, ""))

  property Item target: null
  property Item windowRoot: null
  property Item pressWatcher: null
  readonly property Item strip: target ? target.parent : null
  property int attachTries: 0

  property int wallpaperSerial: 0
  property int stripSerial: 0
  property string stripPath: ""
  property bool stripPending: false

  property bool mistWanted: false
  property bool mistPending: false
  property string mistSpans: ""
  property real mistLevel: mistWanted && bar && bar.transparent && !bar.barHidden ? 1 : 0
  Behavior on mistLevel { NumberAnimation { duration: Style.duration(250); easing.type: Easing.OutCubic } }

  readonly property color themeText: Commons.Color.bar.text
  readonly property color themeContrast: Commons.Color.background

  readonly property bool active: !!target && !!bar && stripImage.status === Image.Ready && fill.w < 0.995

  // The indicators widget in the same section, whose hover reveal the icon joins.
  property Item revealPartner: null
  property Item heldPartner: null
  property bool popupOpen: false
  property var hoveredItems: []
  property bool ownRevealHeld: false
  readonly property bool revealed: previewMode || popupOpen || inTraySection
    || (revealPartner ? revealPartner.revealInactiveIndicators === true : ownRevealHeld)
  readonly property bool growsTowardEnd: fixedEdge === "start"
  readonly property color popupText: Commons.Color.popups.text

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function numberSetting(name, fallback, minimum, maximum) {
    var value = Number(setting(name, fallback))
    return isFinite(value) ? Math.min(maximum, Math.max(minimum, value)) : fallback
  }

  function colorVector(value) {
    var color = typeof value === "string" ? Qt.color(value) : value
    return color ? Qt.vector4d(color.r, color.g, color.b, color.a) : Qt.vector4d(0, 0, 0, 0)
  }

  function colorHex(value) {
    function channel(part) {
      var text = Math.round(Math.min(1, Math.max(0, part)) * 255).toString(16)
      return text.length < 2 ? "0" + text : text
    }
    return "#" + channel(value.r) + channel(value.g) + channel(value.b)
  }

  // The item that fills the bar surface and has the surface's background fills drawn under it.
  function findTarget() {
    var chain = []
    for (var item = root; item; item = item.parent) chain.push(item)
    var top = chain[chain.length - 1]
    if (chain.length < 4 || top.width <= 0 || top.height <= 0) return null

    function fillsSurface(candidate) {
      return Math.abs(candidate.width - top.width) <= 1 && Math.abs(candidate.height - top.height) <= 1
    }

    for (var index = chain.length - 2; index > 0; index--) {
      var candidate = chain[index]
      if (!fillsSurface(candidate)) continue
      var siblings = candidate.parent.children
      for (var position = 0; position < siblings.length && siblings[position] !== candidate; position++) {
        var sibling = siblings[position]
        if ("color" in sibling && fillsSurface(sibling)) {
          windowRoot = top
          return candidate
        }
      }
    }
    return null
  }

  // True once there is nothing more to try.
  function attach() {
    if (target) return true
    var found = findTarget()
    if (!found) return false
    var layer = found.layer
    if ((layer.enabled || layer.effect) && layer.samplerName !== samplerName) {
      console.warn("io.github.scrambletoolsdev.bar-contrast: the bar's widget layer already has an effect, so it is left alone")
      return true
    }
    target = found
    pressWatcher = pressWatcherComponent.createObject(windowRoot)
    layer.samplerName = samplerName
    layer.effect = effectComponent
    layer.enabled = Qt.binding(function() { return root.active })
    stripTimer.restart()
    mistTimer.restart()
    partnerTimer.restart()
    return true
  }

  function detach() {
    if (pressWatcher) pressWatcher.destroy()
    pressWatcher = null
    if (target && target.layer.effect === effectComponent) {
      target.layer.enabled = false
      target.layer.effect = null
      target.layer.samplerName = "source"
    }
    target = null
  }

  Component.onCompleted: attachTimer.start()
  Component.onDestruction: {
    popupOpen = false
    syncPopupHold()
    detach()
  }

  Timer {
    id: attachTimer
    interval: 500
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      root.attachTries += 1
      if (root.attach() || root.attachTries >= 20) stop()
    }
  }

  // Premultiplied fills under the widgets: an opaque or glassy bar, or the Quake console's.
  readonly property vector4d fill: {
    var red = 0, green = 0, blue = 0, alpha = 0
    if (!strip || !target) return Qt.vector4d(0, 0, 0, 0)
    var siblings = strip.children
    for (var index = 0; index < siblings.length && siblings[index] !== target; index++) {
      var sibling = siblings[index]
      if (!sibling.visible || !("color" in sibling)) continue
      var color = sibling.color
      var coverage = color.a * sibling.opacity
      red = color.r * coverage + red * (1 - coverage)
      green = color.g * coverage + green * (1 - coverage)
      blue = color.b * coverage + blue * (1 - coverage)
      alpha = coverage + alpha * (1 - coverage)
    }
    return Qt.vector4d(red, green, blue, alpha)
  }

  readonly property rect targetRect: {
    if (!target || !windowRoot || !strip) return Qt.rect(0, 0, 0, 0)
    var tracked = [target.x, target.y, target.width, target.height, strip.x, strip.y, windowRoot.width, windowRoot.height]
    var origin = target.mapToItem(windowRoot, 0, 0)
    return Qt.rect(origin.x, origin.y, target.width, target.height)
  }

  // Where the bar surface sits on its screen; layer-shell anchors it to the edge.
  readonly property rect surfaceRect: {
    if (!windowRoot || !bar) return Qt.rect(0, 0, 0, 0)
    var surfaceWidth = windowRoot.width
    var surfaceHeight = windowRoot.height
    var left = bar.position === "right" ? Screen.width - surfaceWidth : 0
    var top = bar.position === "bottom" ? Screen.height - surfaceHeight : 0
    return Qt.rect(left, top, surfaceWidth, surfaceHeight)
  }

  readonly property vector4d wallpaperRect: {
    var surfaceWidth = Math.max(1, surfaceRect.width)
    var surfaceHeight = Math.max(1, surfaceRect.height)
    return Qt.vector4d(targetRect.x / surfaceWidth, targetRect.y / surfaceHeight,
      targetRect.width / surfaceWidth, targetRect.height / surfaceHeight)
  }

  // EdgeMist's alpha at the middle of the bar.
  readonly property real mistCoverage: {
    var thickness = vertical ? surfaceRect.width : surfaceRect.height
    if (thickness <= 0 || mistLevel <= 0) return 0
    var middle = vertical ? targetRect.x + targetRect.width / 2 : targetRect.y + targetRect.height / 2
    var fromEdge = bar.position === "bottom" || bar.position === "right" ? thickness - middle : middle
    var depth = Math.min(1, Math.max(0, fromEdge / Math.round(thickness * 1.5)))
    var stops = [[0, 0.62], [0.14, 0.61], [0.28, 0.54], [0.42, 0.40], [0.58, 0.24], [0.72, 0.10], [0.86, 0.02], [1, 0]]
    for (var index = 1; index < stops.length; index++) {
      if (depth > stops[index][0]) continue
      var from = stops[index - 1]
      var to = stops[index]
      return mistLevel * (from[1] + (to[1] - from[1]) * (depth - from[0]) / (to[0] - from[0]))
    }
    return 0
  }

  // The wallpaper under the bar surface, regenerated when the wallpaper changes or the surface moves.
  FileView {
    path: root.stateDir
    watchChanges: true
    printErrors: false
    onFileChanged: root.wallpaperSerial += 1
  }

  readonly property string stripKey: [wallpaperSerial, Screen.width, Screen.height, Screen.devicePixelRatio,
    surfaceRect.x, surfaceRect.y, surfaceRect.width, surfaceRect.height].join(" ")
  onStripKeyChanged: if (target) stripTimer.restart()

  Timer {
    id: stripTimer
    interval: 150
    onTriggered: root.refreshStrip()
  }

  function refreshStrip() {
    if (!target || surfaceRect.width <= 0 || surfaceRect.height <= 0 || Screen.width <= 0 || Screen.height <= 0) return
    if (stripProc.running) {
      stripPending = true
      return
    }
    stripPending = false
    stripSerial += 1
    var screenName = String(Screen.name || "screen").replace(/[^A-Za-z0-9_.-]/g, "_")
    stripProc.command = [
      "timeout", "--kill-after=1s", "30s", "bash", stripScript, backgroundLink,
      String(Screen.width), String(Screen.height), String(Screen.devicePixelRatio),
      String(surfaceRect.x), String(surfaceRect.y), String(surfaceRect.width), String(surfaceRect.height),
      runtimeDir + "/" + screenName + "-" + stripSerial + ".png"
    ]
    stripProc.running = true
  }

  Process {
    id: stripProc
    stdout: StdioCollector { id: stripOut }
    onExited: function(exitCode) {
      var path = String(stripOut.text || "").trim()
      root.stripPath = exitCode === 0 && path.charAt(0) === "/" ? path : ""
      if (root.stripPending) root.refreshStrip()
    }
  }

  Image {
    id: stripImage
    visible: false
    source: root.stripPath ? Util.fileUrl(root.stripPath) : ""
    asynchronous: true
    cache: false
    smooth: true
  }

  // Whether the bar has its mist up, asked of omarchy-bar-text-color the way the bar asks it.
  function collectSlots(item, found, depth) {
    if (!item || depth > 32) return
    var children = item.children
    for (var index = 0; index < children.length; index++) {
      var child = children[index]
      if ("widgetKey" in child && "region" in child && "widgetWidth" in child) found.push(child)
      else collectSlots(child, found, depth + 1)
    }
  }

  function widgetSpans() {
    if (!target || !windowRoot) return ""
    var length = vertical ? windowRoot.height : windowRoot.width
    if (length <= 0) return ""
    var slots = []
    collectSlots(target, slots, 0)
    var spans = []
    for (var index = 0; index < slots.length; index++) {
      var slot = slots[index]
      if (!slot.visible || slot.widgetWidth <= 0 || slot.widgetHeight <= 0 || slot.region === "tray") continue
      var point = slot.mapToItem(null, 0, 0)
      var start = (vertical ? point.y : point.x) / length
      var end = start + (vertical ? slot.height : slot.width) / length
      if (end <= start || end <= 0 || start >= 1) continue
      spans.push([Math.max(0, start), Math.min(1, end)])
    }
    spans.sort(function(first, second) { return first[0] - second[0] })
    var joined = []
    for (var position = 0; position < spans.length; position++) {
      var last = joined[joined.length - 1]
      if (last && spans[position][0] - last[1] <= 0.02) last[1] = Math.max(last[1], spans[position][1])
      else joined.push(spans[position])
    }
    return joined.map(function(span) {
      return (Math.floor(span[0] * 100) / 100).toFixed(2) + "-" + (Math.ceil(span[1] * 100) / 100).toFixed(2)
    }).join(",")
  }

  function trayDrawerOut() {
    var slots = []
    collectSlots(target, slots, 0)
    return slots.some(function(slot) { return slot.activeItem && slot.activeItem.revealExtent > 0 })
  }

  readonly property string mistKey: [wallpaperSerial, colorHex(themeText), colorHex(themeContrast),
    bar ? bar.position : "", bar ? bar.barSize : 0, bar ? bar.transparent : false,
    bar ? JSON.stringify(bar.layoutConfig || {}) : "", surfaceRect.width, surfaceRect.height].join(" ")
  onMistKeyChanged: if (target) {
    mistTimer.restart()
    partnerTimer.restart()
  }

  Timer {
    id: mistTimer
    interval: 300
    onTriggered: root.refreshMist()
  }

  // Picks up widgets that show or hide themselves.
  Timer {
    interval: 10000
    repeat: true
    running: !!root.target && !!root.bar && root.bar.transparent
    onTriggered: if (!root.trayDrawerOut() && root.widgetSpans() !== root.mistSpans) root.refreshMist()
  }

  function refreshMist() {
    if (!target || !bar || !bar.transparent) {
      mistWanted = false
      return
    }
    if (mistProc.running) {
      mistPending = true
      return
    }
    mistPending = false
    mistSpans = widgetSpans()
    mistProc.command = [
      "omarchy-bar-text-color", String(bar.position), String(bar.barSize),
      colorHex(themeText), colorHex(themeContrast), "--spans", mistSpans
    ]
    mistProc.running = true
  }

  Process {
    id: mistProc
    stdout: StdioCollector { id: mistOut }
    onExited: function(exitCode) {
      var answer = String(mistOut.text || "").trim().split("\n")[0]
      if (exitCode === 0 && (answer === "mist" || /^#[0-9A-Fa-f]{6}$/.test(answer))) root.mistWanted = answer === "mist"
      if (root.mistPending) root.refreshMist()
    }
  }

  function ownSlot() {
    for (var item = root.parent; item; item = item.parent) {
      if ("widgetKey" in item && "region" in item) return item
    }
    return null
  }

  function findRevealPartner() {
    var own = ownSlot()
    if (!own || !target) return null
    var slots = []
    collectSlots(target, slots, 0)
    for (var index = 0; index < slots.length; index++) {
      var slot = slots[index]
      var item = slot.activeItem
      if (slot === own || slot.region !== own.region || !item) continue
      if ("revealInactiveIndicators" in item && typeof item.setIndicatorItemHovered === "function") return item
    }
    return null
  }

  Timer {
    id: partnerTimer
    interval: 500
    onTriggered: root.revealPartner = root.findRevealPartner()
  }

  // Picks up an indicators widget that is added, moved or reloaded.
  Timer {
    interval: 5000
    repeat: true
    running: !!root.target && !root.previewMode
    onTriggered: root.revealPartner = root.findRevealPartner()
  }

  // Called by the icon and the hover zone, the way an indicator calls its indicators widget.
  function setIndicatorItemHovered(hovered, item) {
    var items = hoveredItems.filter(function(other) { return other !== item })
    if (hovered) items.push(item)
    hoveredItems = items
    if (items.length > 0) {
      hideTimer.stop()
      ownRevealHeld = true
    } else {
      hideTimer.restart()
    }
  }

  Timer {
    id: hideTimer
    interval: 120
    onTriggered: if (root.hoveredItems.length === 0) root.ownRevealHeld = false
  }

  // Holds the indicators revealed while the popup is open.
  QtObject { id: popupHold }

  function syncPopupHold() {
    var wanted = popupOpen ? revealPartner : null
    if (heldPartner === wanted) return
    if (heldPartner) heldPartner.setIndicatorItemHovered(false, popupHold)
    heldPartner = wanted
    if (heldPartner) heldPartner.setIndicatorItemHovered(true, popupHold)
  }

  onPopupOpenChanged: syncPopupHold()
  onRevealPartnerChanged: syncPopupHold()

  function close() {
    popupOpen = false
  }

  function barPressed(scenePosition) {
    if (!popupOpen) return
    var local = button.mapFromItem(null, scenePosition.x, scenePosition.y)
    if (!button.contains(local)) close()
  }

  // Closes the popup on a press anywhere else on this bar surface, which the popup's focus grab lets through.
  Component {
    id: pressWatcherComponent

    Item {
      anchors.fill: parent
      z: 1000000

      PointHandler {
        acceptedButtons: Qt.AllButtons
        onActiveChanged: if (active) root.barPressed(point.scenePosition)
      }
    }
  }

  function snapThreshold(value) {
    return Math.min(21, Math.max(1, Math.round(Number(value) * 10) / 10))
  }

  function ratioText(value) {
    return value <= 1.0001 ? strings.t("off") : strings.t("ratio").arg(Commons.I18n.formatNumber(value, 1))
  }

  function previewThreshold(value) {
    settleTimer.stop()
    pendingThreshold = snapThreshold(value)
  }

  function commitThreshold(value) {
    previewThreshold(value)
    if (previewMode) return
    if (saveProc.running) {
      saveQueued = true
      return
    }
    startSave()
  }

  function startSave() {
    saveQueued = false
    saveProc.command = ["omarchy", "bar", "set", "io.github.scrambletoolsdev.bar-contrast", "threshold", pendingThreshold.toFixed(1), "--json"]
    saveProc.running = true
  }

  function clearPending() {
    settleTimer.stop()
    pendingThreshold = NaN
  }

  Process {
    id: saveProc
    onExited: function(exitCode) {
      if (root.saveQueued) {
        root.startSave()
      } else if (exitCode !== 0) {
        console.warn("io.github.scrambletoolsdev.bar-contrast: could not save the threshold, omarchy bar set exited with " + exitCode)
        root.clearPending()
      } else if (Math.abs(root.savedThreshold - root.pendingThreshold) < 0.001) {
        root.clearPending()
      } else {
        settleTimer.restart()
      }
    }
  }

  // Falls back to the saved value if the shell never reports the change.
  Timer {
    id: settleTimer
    interval: 3000
    onTriggered: root.pendingThreshold = NaN
  }

  Connections {
    target: root.bar
    ignoreUnknownSignals: true
    function onActivePopoutChanged() {
      if (root.popupOpen && root.bar && root.bar.activePopout !== root) root.popupOpen = false
    }
  }

  // Where the hidden icon would show, for when no indicators widget shares the section.
  Item {
    z: -1
    visible: !root.revealPartner && !root.previewMode
    readonly property real reach: (root.vertical ? button.implicitHeight : button.implicitWidth) * (root.revealed ? 0.5 : 1)
    readonly property real alongStart: root.growsTowardEnd ? 0 : -reach
    readonly property real alongLength: (root.vertical ? root.implicitHeight : root.implicitWidth) + reach
    x: root.vertical ? 0 : alongStart
    y: root.vertical ? alongStart : 0
    width: root.vertical ? root.implicitWidth : alongLength
    height: root.vertical ? alongLength : root.implicitHeight

    HoverHandler {
      onHoveredChanged: root.setIndicatorItemHovered(hovered, parent)
    }
  }

  Item {
    width: root.width
    height: root.height
    clip: true

    BarIconButton {
      id: button
      width: implicitWidth
      height: implicitHeight
      x: root.vertical || root.growsTowardEnd ? 0 : parent.width - width
      y: !root.vertical || root.growsTowardEnd ? 0 : parent.height - height
      bar: root.bar
      text: "󰆗"
      tooltipText: strings.t("tooltip")
      horizontalMargin: 5
      verticalPadding: 5
      fixedWidth: root.vertical ? -1 : Style.bar.statusSlot
      fixedHeight: root.vertical ? Style.bar.statusSlot : -1
      useActiveColor: false
      keepSpace: true
      dimmed: !root.popupOpen
      concealed: !root.revealed
      interactive: root.revealed
      maintainIndicatorReveal: true
      revealHost: root.revealPartner || root
      onPressed: function(mouseButton) {
        if (mouseButton === Qt.LeftButton) root.popupOpen = !root.popupOpen
      }
    }
  }

  PopupCard {
    id: card
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: card.fittedContentWidth(Style.space(300))
    contentHeight: card.fittedContentHeight(content.implicitHeight)

    Column {
      id: content
      width: parent.width
      spacing: Style.space(8)

      Item {
        width: parent.width
        height: Math.max(titleText.implicitHeight, valueText.implicitHeight)

        Text {
          id: titleText
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: strings.t("title")
          color: root.popupText
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }

        Text {
          id: valueText
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: root.ratioText(slider.liveValue)
          color: root.popupText
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }

      PanelSlider {
        id: slider
        width: parent.width
        bar: root.bar
        minimum: 1
        maximum: 7
        step: 0.1
        value: Math.min(maximum, root.threshold)
        onMoved: function(value) { root.previewThreshold(value) }
        onReleased: function(value) { root.commitThreshold(value) }
        onRightClicked: root.commitThreshold(3)
      }

      Text {
        width: parent.width
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        text: strings.t("hint").arg(root.ratioText(3))
        color: root.popupText
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }
    }
  }

  Component {
    id: effectComponent

    ShaderEffect {
      property var barContrastSource: null
      readonly property var wallpaper: stripImage
      readonly property vector4d themeText: root.colorVector(root.themeText)
      readonly property vector4d themeContrast: root.colorVector(root.themeContrast)
      readonly property vector4d fillColor: root.fill
      readonly property vector4d mistColor: root.colorVector(root.bar ? root.bar.background : "black")
      readonly property vector4d wallpaperRect: root.wallpaperRect
      readonly property vector2d wallpaperTexel: Qt.vector2d(1 / Math.max(1, stripImage.implicitWidth), 1 / Math.max(1, stripImage.implicitHeight))
      readonly property real threshold: root.threshold
      readonly property real mistCoverage: root.mistCoverage
      readonly property real blurRadius: root.blurRadius
      fragmentShader: root.shaderUrl
    }
  }
}
