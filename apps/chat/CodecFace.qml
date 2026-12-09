pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client/Codec.js" as Codec
import "kit/ui"

// CodecFace is one end of a channel: a sharp-cornered 4:5 portrait frame on full
// view (square on mini parallel tiles) with either the agent's configured
// picture or a tactical silhouette fallback, and the uppercase name under it.
ColumnLayout {
  id: face

  // The chat's conversation (for colours), AgentImages instance, participant
  // slug, frame sizing, active highlight state, ring tone, and user identity.
  required property var app
  required property var images
  required property string who
  required property bool active
  required property color ring
  property real side: Theme.size.codecMiniPortrait
  property real portraitWidth: side
  property real portraitHeight: named ? Math.round(portraitWidth * 1.25) : portraitWidth
  property bool named: true
  property var me: null

  readonly property color tone: who === "you" ? Theme.primary : app.toneOf(who)
  readonly property url imageUrl: face.who !== "you" && face.images && face.images.files && face.images.agents
    ? face.images.source(face.who) : ""
  readonly property bool photoReady: photo.status === Image.Ready

  spacing: Theme.space.tight

  Rectangle {
    Layout.alignment: Qt.AlignHCenter
    Layout.preferredWidth: face.portraitWidth
    Layout.preferredHeight: face.portraitHeight
    clip: true
    radius: face.named ? Theme.radius.panel : Theme.radius.ctrl
    color: Theme.rail
    border.width: face.active ? 2 : 1
    border.color: face.active ? face.ring : Theme.rim

    Behavior on border.color { ColorAnimation { duration: Theme.reducedMotion ? 0 : 150 } }

    // Tactical operator silhouette + CRT scanline fallback when no picture is ready.
    Canvas {
      id: silhouette
      visible: !face.photoReady
      anchors { fill: parent; margins: 1 }

      onWidthChanged: requestPaint()
      onHeightChanged: requestPaint()
      Connections {
        target: face
        function onToneChanged() { silhouette.requestPaint() }
        function onActiveChanged() { silhouette.requestPaint() }
        function onRingChanged() { silhouette.requestPaint() }
        function onNamedChanged() { silhouette.requestPaint() }
        function onWhoChanged() { silhouette.requestPaint() }
      }

      onPaint: {
        const ctx = getContext("2d")
        const w = width
        const h = height
        ctx.clearRect(0, 0, w, h)
        if (w <= 2 || h <= 2)
          return

        // Tinted vertical phosphor backdrop.
        const grad = ctx.createLinearGradient(0, 0, 0, h)
        grad.addColorStop(0, Qt.alpha(face.tone, 0.04))
        grad.addColorStop(1, Qt.alpha(face.tone, 0.14))
        ctx.fillStyle = grad
        ctx.fillRect(0, 0, w, h)

        // Subtle horizontal scanlines every 4 px.
        ctx.fillStyle = Qt.alpha(face.tone, 0.06)
        for (let y = 2; y < h; y += 4)
          ctx.fillRect(0, y, w, 1)

        // Unified operator bust silhouette anchored to the bottom edge.
        const cx = w * 0.5
        const headRx = w * 0.175
        const headRy = h * 0.165
        const headCy = h * 0.36
        const shoulderTop = h * 0.61
        const shoulderHalf = w * 0.36
        const neckHalf = headRx * 0.52
        const neckBottom = h * 0.57
        const jawHalf = headRx * 0.52
        const jawY = headCy + headRy * 0.85

        ctx.save()
        ctx.fillStyle = Qt.alpha(face.tone, face.active ? 0.28 : 0.20)
        ctx.strokeStyle = Qt.alpha(face.tone, face.active ? 0.65 : 0.45)
        ctx.lineWidth = Math.max(1, face.named ? 1.5 : 1)

        ctx.beginPath()
        ctx.moveTo(cx - shoulderHalf, h + 2)
        ctx.quadraticCurveTo(cx - shoulderHalf * 0.96, shoulderTop, cx - neckHalf, neckBottom)
        ctx.lineTo(cx - jawHalf, jawY)
        ctx.bezierCurveTo(cx - headRx * 0.92, headCy + headRy * 0.65, cx - headRx, headCy + headRy * 0.40, cx - headRx, headCy)
        ctx.bezierCurveTo(cx - headRx, headCy - headRy * 0.55, cx - headRx * 0.55, headCy - headRy, cx, headCy - headRy)
        ctx.bezierCurveTo(cx + headRx * 0.55, headCy - headRy, cx + headRx, headCy - headRy * 0.55, cx + headRx, headCy)
        ctx.bezierCurveTo(cx + headRx, headCy + headRy * 0.40, cx + headRx * 0.92, headCy + headRy * 0.65, cx + jawHalf, jawY)
        ctx.lineTo(cx + neckHalf, neckBottom)
        ctx.quadraticCurveTo(cx + shoulderHalf * 0.96, shoulderTop, cx + shoulderHalf, h + 2)
        ctx.closePath()
        ctx.fill()
        ctx.stroke()
        ctx.restore()
      }
    }

    Image {
      id: photo
      visible: face.photoReady
      anchors { fill: parent; margins: 1 }
      source: face.imageUrl
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      smooth: true
      mipmap: true
    }
  }

  Label {
    visible: face.named
    Layout.alignment: Qt.AlignHCenter
    text: Codec.displayName(face.who).toUpperCase()
    color: face.active ? Theme.foreground : Theme.dim
    font.bold: face.active
    font.pixelSize: Theme.type.meta.size
    font.letterSpacing: Theme.type.meta.tracking
  }
}
