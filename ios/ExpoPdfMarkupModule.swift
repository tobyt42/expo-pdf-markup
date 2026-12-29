import ExpoModulesCore

public class ExpoPdfMarkupModule: Module {
  public func definition() -> ModuleDefinition {
    Name("ExpoPdfMarkup")

    AsyncFunction("provideTextInput") { (viewTag: Int, text: String?) in
      DispatchQueue.main.async {
        guard let view = self.appContext?.findView(withTag: viewTag, ofType: ExpoPdfMarkupView.self) else { return }
        view.provideTextInput(text: text)
      }
    }

    View(ExpoPdfMarkupView.self) {
      Prop("source") { (view: ExpoPdfMarkupView, source: String) in
        view.loadPdf(from: source)
      }

      Prop("page") { (view: ExpoPdfMarkupView, page: Int) in
        view.goToPage(page)
      }

      Prop("backgroundColor") { (view: ExpoPdfMarkupView, color: UIColor?) in
        view.setBackgroundColor(color)
      }

      Prop("annotations") { (view: ExpoPdfMarkupView, json: String?) in
        view.loadAnnotations(from: json)
      }

      Prop("readOnlyAnnotations") { (view: ExpoPdfMarkupView, json: String?) in
        view.loadReadOnlyAnnotations(from: json)
      }

      Prop("readOnlyAnnotationsOpacity") { (view: ExpoPdfMarkupView, opacity: Double?) in
        view.setReadOnlyAnnotationsOpacity(CGFloat(opacity ?? 1))
      }

      Prop("displayMode") { (view: ExpoPdfMarkupView, mode: String?) in
        view.setDisplayMode(mode ?? "continuous")
      }

      Prop("annotationMode") { (view: ExpoPdfMarkupView, mode: String?) in
        view.setAnnotationMode(mode ?? "none")
      }

      Prop("annotationColor") { (view: ExpoPdfMarkupView, color: String?) in
        view.annotationColor = color ?? "#FF0000"
      }

      Prop("annotationLineWidth") { (view: ExpoPdfMarkupView, width: Double?) in
        view.annotationLineWidth = CGFloat(width ?? 2.0)
      }

      Prop("annotationFontFamily") { (view: ExpoPdfMarkupView, font: String?) in
        view.annotationFontFamily = font
      }

      Prop("stampText") { (view: ExpoPdfMarkupView, value: String?) in
        view.stampText = value
      }

      Prop("stampSize") { (view: ExpoPdfMarkupView, value: Double?) in
        view.stampSize = CGFloat(value ?? 48.0)
      }

      Prop("useJsTextDialog") { (view: ExpoPdfMarkupView, use: Bool?) in
        view.useJsTextDialog = use ?? false
      }

      Prop("inkPointFormat") { (view: ExpoPdfMarkupView, format: String?) in
        view.inkPointFormat = InkPointFormat(prop: format)
      }

      Events("onPageChanged", "onLoadComplete", "onError", "onAnnotationsChanged", "onTextInputRequested")
    }
  }
}
