"""File Toolkit vector artwork shared by the home page and the tool picker."""

from PySide6.QtCore import QPointF, QRectF, Qt
from PySide6.QtGui import (
    QColor,
    QFont,
    QIcon,
    QLinearGradient,
    QPainter,
    QPainterPath,
    QPen,
    QPixmap,
)
from PySide6.QtSvg import QSvgRenderer
from PySide6.QtWidgets import QComboBox, QWidget

SHAPES = {
    "history": ("#5355ce", "M3 10a9 9 0 1 1 2 8 M3 4v6h6 M12 7v5l4 2"),
    "copy-page": (
        "#5355ce",
        "M5 16H3V3H16V5 M8 8H21V21H8Z M8 18L12 14L15 17L18 13L21 16 M12 11h.3",
    ),
    "pdf": (
        "#d84350",
        "M5 3h9l5 5v13H5z M14 3v6h5 M7 17c7-1 4-9 3-5-1 3 5 7 6 5 2-3-8-3-9 0z",
    ),
    "merge": ("#5956cb", "M3 7l9-4 9 4-9 4z M3 12l9 4 9-4 M3 17l9 4 9-4"),
    "crop": ("#d14d66", "M6 3v15h15 M3 6h15v15"),
    "join": ("#177a93", "M3 5h18v14H3z M12 5v14"),
    "split": (
        "#cd6233",
        "M8 8a3 3 0 1 1-6 0 3 3 0 0 1 6 0 M8 17a3 3 0 1 1-6 0 3 3 0 0 1 6 0 M8 9l13 10 M8 16L21 5",
    ),
    "rotate": ("#9756cf", "M4 10a8 8 0 1 1 1 7 M4 4v6h6 M9 10h6v6H9z"),
    "grid": ("#087f72", "M4 4h6v6H4z M14 4h6v6h-6z M4 14h6v6H4z M14 14h6v6h-6z"),
    "compress": (
        "#0a8a61",
        "M4 4l6 6 M5 10h5V5 M20 20l-6-6 M14 19v-5h5 M4 17v3h3 M17 4h3v3",
    ),
    "png": ("#21815f", "M3 4h18v16H3z M4 17l5-5 4 4 3-3 5 5 M15 8h1"),
    "jpg": ("#437aca", "M4 5h16v14H4z M5 18l6-7 4 5 2-2 3 4 M15 9h1"),
    "long": ("#9b52bd", "M6 3h12v18H6z M9 8l3-3 3 3 M9 16l3 3 3-3 M12 6v12"),
    "text": (
        "#5355ce",
        "M3 8V3h5 M16 3h5v5 M3 16v5h5 M16 21h5v-5 M8 9V7h8v2 M12 7v10 M10 17h4",
    ),
    "gray": (
        "#717995",
        "M12 3a9 9 0 1 1 0 18 9 9 0 1 1 0-18 M12 3v18 M15 5v14 M18 8v8",
    ),
    "extract": ("#266ccb", "M5 3h10v7 M5 3v18h10v-7 M10 12h11 M18 9l3 3-3 3"),
    "reverse": ("#d06a27", "M7 20V4 M3 8l4-4 4 4 M17 4v16 M13 16l4 4 4-4"),
    "clean": ("#20836f", "M4 7h16 M6 7l1 14h10l1-14 M9 7V4h6v3 M10 11v6 M14 11v6"),
    "photo": ("#168b7b", "M3 4h18v16H3z M4 17l5-5 4 4 3-3 5 5 M15 8h1"),
    "docx": ("#2865d2", "M5 3h10l4 4v14H5z M8 10l2 7 2-5 2 5 2-7"),
    "xlsx": ("#138454", "M4 4h16v16H4z M4 9h16 M4 14h16 M10 9v11"),
    "pptx": ("#d75530", "M3 4h18v13H3z M12 17v4 M8 21h8 M10 8l5 3-5 3z"),
    "searchable": (
        "#7751cd",
        "M16 19v2H4V3h11l4 4v4 M15 8V3 M18 14a4 4 0 1 1-8 0 4 4 0 0 1 8 0 M17 17l5 5",
    ),
    "scan": (
        "#078684",
        "M4 9V4h5 M15 4h5v5 M4 15v5h5 M15 20h5v-5 M4 12h16 M9 8h6 M9 16h6",
    ),
    "mark": ("#347ade", "M12 3Q5 12 5 15a7 7 0 0 0 14 0Q19 12 12 3z M9 15q0 3 3 3"),
    "protect": ("#b87520", "M5 10h14v11H5z M8 10V7a4 4 0 0 1 8 0v3 M12 14v3"),
    "resize": (
        "#388a59",
        "M5 9V4h5 M14 4h6v6 M4 14v6h6 M14 20h6v-6 M4 20l6-6 M20 4l-6 6",
    ),
    "codes": ("#3d67b1", "M4 4h6v6H4z M14 4h6v6h-6z M4 14h6v6H4z M14 14v3h3v3h3v-6"),
    "redact": ("#424771", "M5 4h14v16H5z M8 8h8 M4 11h16v4H4z"),
    "csv": ("#158058", "M4 3h16v18H4z M4 9h16 M10 9v12 M14 13h2 M14 17h2"),
    "md": ("#565cbf", "M2 5h20v14H2z M6 15V9l3 3 3-3v6 M17 9v6 M15 13l2 2 2-2"),
    "rtf": ("#8a54c0", "M5 3h14v18H5z M9 8h6 M12 8v5 M10 13h4 M9 17h6"),
    "html": ("#cc6732", "M7 7l-5 5 5 5 M17 7l5 5-5 5 M14 5l-4 14"),
    "cutout": (
        "#8b51bc",
        "M10 3H4v6 M20 9V3h-6 M4 15v6h6 M14 21h6v-6 M15 9a3 3 0 1 1-6 0 3 3 0 1 1 6 0 M7 17q5-8 10 0",
    ),
    "cards": (
        "#4071ba",
        "M3 5h18v14H3z M10 10a2 2 0 1 1-4 0 2 2 0 1 1 4 0 M5 16q3-5 6 0 M14 10h4 M14 14h3",
    ),
    "images": ("#028169", "M7 4h14v13H7z M3 8v13h14 M7 15l5-5 4 4 2-2 3 3 M16 8h1"),
    "slice": ("#357dae", "M3 4h6v16H3z M15 4h6v16h-6z M12 3v3 M12 10v4 M12 18v3"),
    "outline": ("#3765b5", "M4 4h9v16l-4.5-3L4 20z M17 6h4 M17 11h4 M17 16h4"),
    "edit": ("#385dca", "M18 3l3 3-12 12-4 1 1-4z M14 7l3 3 M13 20h8"),
    "sign": (
        "#8d48bf",
        "M2 17Q10 13 9 5C8-2 1 18 6 17Q9 16 11 12Q11 19 15 14L17 16H21 M3 21H21",
    ),
    "form": ("#088371", "M6 5H4v16h16V5h-2 M8 3h8v5H8z M8 14l3 3 5-6"),
    "find": ("#2f6cb6", "M15 9A6 6 0 1 1 3 9a6 6 0 1 1 12 0 M13 14l7 7 M6 9h6"),
    "highlights": ("#ca7931", "M15 3l6 6L12 18 6 12z M7 14l-4 4h5l2-2 M3 21h11"),
    "compare": (
        "#5862c1",
        "M4 3h6v18H4z M14 3h6v18h-6z M6 8h2 M16 8h2 M6 12h2 M16 16h2",
    ),
    "visual": ("#17847c", "M2 12Q12-3 22 12Q12 27 2 12z M12 4v16 M12 9a3 3 0 0 1 0 6"),
    "format": ("#2974b5", "M3 8h17l-5-5 M21 16H4l5 5"),
    "assembly": (
        "#8e4ec0",
        "M4 3h6v6H4z M14 3h6v6h-6z M9 16h6v5H9z M7 9v4h10V9 M12 13v3",
    ),
    "sheets": ("#138464", "M3 3h13v13H3z M7 20h13V7 M3 8h13 M8 8v8 M12 11v2 M11 12h2"),
    "slim": ("#d36435", "M4 3h16v18H4z M8 6v3h3 M16 18v-3h-3 M11 9L7 5 M13 15l4 4"),
}


def symbol(key):
    color, path = SHAPES[key]
    xml = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 36 36">
    <rect width="36" height="36" rx="10" fill="{color}" fill-opacity=".10"/>
    <path transform="translate(6 6)" d="{path}" fill="none" stroke="{color}"
          stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>'''
    pix = QPixmap(108, 108)
    pix.fill(Qt.transparent)
    painter = QPainter(pix)
    QSvgRenderer(xml.encode()).render(painter)
    painter.end()
    return QIcon(pix)


class DocumentStack(QWidget):
    """Three folded sheets, drawn at the display's native resolution."""

    def __init__(self):
        super().__init__()
        self.setAttribute(Qt.WA_TransparentForMouseEvents)
        self.setFixedWidth(250)
        self.setMinimumHeight(72)

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.translate(self.width() / 2, self.height() / 2)
        scale = min(1.25, self.height() / 126)
        p.scale(scale, scale)
        p.setPen(QPen(QColor("#d7dafb"), 1))
        p.drawEllipse(QPointF(0, 0), 58, 58)
        for name, color, x, y, angle, zoom in (
            ("DOC", "#296be8", -48, 4, -18, 0.9),
            ("JPG", "#10967f", 48, 4, 17, 0.9),
            ("PDF", "#e94e57", 0, -3, -4, 1),
        ):
            p.save()
            p.translate(x, y)
            p.rotate(angle)
            p.scale(zoom, zoom)
            p.translate(-31, -41)
            paper = QPainterPath()
            paper.moveTo(6, 0)
            paper.lineTo(47, 0)
            paper.lineTo(62, 15)
            paper.lineTo(62, 76)
            paper.quadTo(62, 82, 56, 82)
            paper.lineTo(6, 82)
            paper.quadTo(0, 82, 0, 76)
            paper.lineTo(0, 6)
            paper.quadTo(0, 0, 6, 0)
            paper.closeSubpath()
            for width in range(10, 0, -2):
                p.setPen(
                    QPen(
                        QColor(44, 61, 132, 5),
                        width,
                        Qt.SolidLine,
                        Qt.RoundCap,
                        Qt.RoundJoin,
                    )
                )
                p.drawPath(paper.translated(0, 2))
            p.setPen(Qt.NoPen)
            surface = QLinearGradient(0, 0, 0, 82)
            surface.setColorAt(0, QColor("#ffffff"))
            surface.setColorAt(1, QColor("#fbfcff"))
            p.fillPath(paper, surface)
            tint = QColor(color)
            tint.setAlpha(66)
            p.setBrush(tint)
            flap = QPainterPath()
            flap.moveTo(47, 0)
            flap.lineTo(47, 11)
            flap.quadTo(47, 15, 51, 15)
            flap.lineTo(62, 15)
            p.drawPath(flap)
            p.setBrush(QColor(color))
            tag = QRectF(9, 14, 32, 15)
            p.drawRoundedRect(tag, 4, 4)
            font = QFont("Arial")
            font.setPixelSize(9)
            font.setWeight(QFont.Bold)
            p.setFont(font)
            p.setPen(Qt.white)
            p.drawText(tag, Qt.AlignCenter, name)
            p.setPen(Qt.NoPen)
            p.setBrush(tint)
            if name == "JPG":
                p.drawRoundedRect(QRectF(9, 36, 44, 31), 4, 4)
                p.setBrush(Qt.white)
                p.drawEllipse(QPointF(21, 45), 4, 4)
                mountains = QPainterPath()
                mountains.moveTo(10, 65)
                mountains.lineTo(26, 53)
                mountains.lineTo(31, 57)
                mountains.lineTo(41, 48)
                mountains.lineTo(52, 65)
                p.drawPath(mountains)
            else:
                for i, w in enumerate((28, 44, 41, 31)):
                    tint.setAlpha(84 if i == 0 else 43)
                    p.setBrush(tint)
                    p.drawRoundedRect(QRectF(9, 36 + i * 9, w, 3), 1.5, 1.5)
            p.restore()
        p.end()


class Picker(QComboBox):
    def paintEvent(self, event):
        super().paintEvent(event)
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.setPen(
            QPen(
                QColor("#767d95" if self.isEnabled() else "#afb3c0"),
                1.7,
                Qt.SolidLine,
                Qt.RoundCap,
                Qt.RoundJoin,
            )
        )
        p.translate(self.width() - 13, self.height() / 2)
        chevron = QPainterPath(QPointF(-4, -1.5))
        chevron.lineTo(0, 2)
        chevron.lineTo(4, -1.5)
        p.drawPath(chevron)
        p.end()
