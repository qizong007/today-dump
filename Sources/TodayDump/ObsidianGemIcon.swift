import SwiftUI

/// Minimal geometric crystal badge shown only when an enclosing `.obsidian` Vault is auto-detected.
struct ObsidianGemIcon: View {
    var size: CGFloat = 12

    var body: some View {
        Canvas { ctx, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height

            var outer = Path()
            outer.move(to: CGPoint(x: w * 0.56, y: h * 0.04))
            outer.addLine(to: CGPoint(x: w * 0.90, y: h * 0.36))
            outer.addLine(to: CGPoint(x: w * 0.72, y: h * 0.96))
            outer.addLine(to: CGPoint(x: w * 0.24, y: h * 0.84))
            outer.addLine(to: CGPoint(x: w * 0.10, y: h * 0.44))
            outer.closeSubpath()

            ctx.fill(
                outer,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.67, green: 0.52, blue: 0.99),
                        Color(red: 0.46, green: 0.28, blue: 0.88)
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: w, y: h)
                )
            )

            var facet = Path()
            facet.move(to: CGPoint(x: w * 0.56, y: h * 0.04))
            facet.addLine(to: CGPoint(x: w * 0.44, y: h * 0.52))
            facet.addLine(to: CGPoint(x: w * 0.72, y: h * 0.96))
            facet.addLine(to: CGPoint(x: w * 0.90, y: h * 0.36))
            facet.closeSubpath()

            ctx.fill(facet, with: .color(Color.white.opacity(0.22)))
        }
        .frame(width: size, height: size)
    }
}
