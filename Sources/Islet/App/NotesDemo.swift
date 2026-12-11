#if DEBUG
import Foundation

/// Sample notes for the snapshot and README renderers.
enum NotesDemo {
    static func notes() -> [Note] {
        let now = Date()
        var text = Note(kind: .text)
        text.text = """
        Soutenance projet tutoré
        Passer sur la démo de l'île en premier
        ☑ Exporter les maquettes Figma
        ☑ Répéter la démo deux fois
        ☐ Imprimer le rapport (3 ex.)
        ☐ Réserver la salle B204
        • Penser à l'adaptateur HDMI
        """
        text.modified = now.addingTimeInterval(-120)

        var sketch = Note(kind: .sketch)
        sketch.strokes = strokes()
        sketch.modified = now.addingTimeInterval(-3600)

        var groceries = Note(kind: .text)
        groceries.text = "Courses\n☐ Pain\n☐ Café\n☑ Lait"
        groceries.modified = now.addingTimeInterval(-86_400 * 1.2)

        var idea = Note(kind: .text)
        idea.text = "Idée d'app\nUn minuteur Pomodoro qui vit dans l'encoche"
        idea.modified = now.addingTimeInterval(-86_400 * 9)
        return [text, sketch, groceries, idea]
    }

    /// A small diagram: two boxes, an arrow, a circled word, a highlight and a squiggle.
    static func strokes() -> [InkStroke] {
        func shape(_ tool: InkTool, _ a: CGPoint, _ b: CGPoint, _ color: InkColor = .ink) -> InkStroke {
            InkStroke(tool: tool, color: color, width: 3, points: [InkPoint(x: a.x, y: a.y), InkPoint(x: b.x, y: b.y)])
        }
        func freehand(_ tool: InkTool, _ color: InkColor, width: CGFloat, _ f: (CGFloat) -> CGPoint, steps: Int = 60) -> InkStroke {
            var points: [InkPoint] = []
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let p = f(t)
                points.append(InkPoint(x: p.x, y: p.y, pressure: 0.55 + 0.35 * sin(t * .pi)))
            }
            return InkStroke(tool: tool, color: color, width: width, points: points)
        }
        return [
            freehand(.highlighter, .yellow, width: 15.6, { CGPoint(x: 28 + 104 * $0, y: 36 + sin($0 * 3) * 1.5) }),
            shape(.rectangle, CGPoint(x: 22, y: 60), CGPoint(x: 140, y: 120)),
            shape(.rectangle, CGPoint(x: 240, y: 60), CGPoint(x: 360, y: 120), .blue),
            shape(.arrow, CGPoint(x: 150, y: 90), CGPoint(x: 230, y: 90), .red),
            shape(.ellipse, CGPoint(x: 236, y: 140), CGPoint(x: 366, y: 190), .green),
            // "Idée" squiggle written by hand.
            freehand(.pen, .ink, width: 3, { t in CGPoint(x: 40 + 90 * t, y: 155 + sin(t * .pi * 5) * 10 * (1 - t * 0.4)) }, steps: 90),
            freehand(.pen, .ink, width: 3, { t in CGPoint(x: 52 + 70 * t, y: 186 + sin(t * .pi * 2) * 3) }),
        ]
    }
}
#endif
