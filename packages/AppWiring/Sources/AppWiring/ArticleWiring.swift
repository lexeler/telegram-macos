import InstantPageRendering
import LoomUI
import PlatformServices
import SwiftMath

func installArticleHooks() {
    InstantPageRenderHooks.install(instantPageRenderHooks())
    installInstantPageHooks(instantPageHooks { nil })
}

public func instantPageRenderHooks(
    picture: @escaping (PlatformFormulaDrawing, PlatformColor) -> LoomImage? = { LoomImage.formula($0, color: $1) }
) -> InstantPageRenderHooks {
    InstantPageRenderHooks { latex, fontSize, color, mode, authoring in
        let mode: MTMathUILabelMode = mode == .inline ? .text : .display
        let formula = authoring ? MTMathRenderer.renderForAuthoring(latex: latex, fontSize: fontSize, mode: mode)
            : MTMathRenderer.render(latex: latex, fontSize: fontSize, mode: mode)
        guard let formula, let image = picture(formula.drawing, color) else { return nil }
        return InstantPageMathRenderResult(image: image, size: formula.size, width: formula.width, ascent: formula.ascent, descent: formula.descent)
    }
}

public func instantPageHooks(audioPlayer: @escaping () -> AnyObject?) -> InstantPageHooks {
    InstantPageHooks(highlightCode: { code, language, isDark, textColor, textFont, italicFont, mediumFont, themeKeys in
        CodeSyntax.cachedSyntax(code: code, language: language, theme: SyntaxterTheme(dark: isDark, textColor: textColor, textFont: textFont, italicFont: italicFont, mediumFont: mediumFont, themeKeys: themeKeys))
    }, audioPlayer: audioPlayer)
}
