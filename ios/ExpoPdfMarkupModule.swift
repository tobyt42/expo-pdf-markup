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

    AsyncFunction("showPoint", showPoint).runOnQueue(.main)
    AsyncFunction("getPosition", getPosition).runOnQueue(.main)
    AsyncFunction("restorePosition", restorePosition).runOnQueue(.main)
    AsyncFunction("pulseMarker") { (viewTag: Int, id: String) in
      self.appContext?.findView(withTag: viewTag, ofType: ExpoPdfMarkupView.self)?.pulseMarker(id)
    }.runOnQueue(.main)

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

      Prop("darkPages") { (view: ExpoPdfMarkupView, enabled: Bool?) in
        view.setDarkPages(enabled ?? false)
      }

      Prop("annotations") { (view: ExpoPdfMarkupView, json: String?) in
        view.loadAnnotations(from: json)
      }

      Prop("markers") { (view: ExpoPdfMarkupView, json: String?) in
        view.loadMarkers(from: json)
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

      Prop("edgeTapsTurnPages") { (view: ExpoPdfMarkupView, enabled: Bool?) in
        view.edgeTapsTurnPages = enabled ?? true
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

      Events(
        "onPageChanged", "onPagePress", "onLoadComplete", "onError", "onAnnotationsChanged", "onTextInputRequested",
        "onMarkerPress", "onMarkerMoved"
      )
    }
  }

  private func showPoint(viewTag: Int, options: [String: Any], promise: Promise) {
    guard let view = appContext?.findView(withTag: viewTag, ofType: ExpoPdfMarkupView.self),
          let page = Self.pageIndex(options["page"]), let point = Self.point(options["point"]) else {
      promise.resolve(false)
      return
    }
    let inset = (options["topInset"] as? NSNumber)?.doubleValue ?? 0
    let animated = options["animated"] as? Bool ?? false
    view.showPoint(page: page, point: point, topInset: CGFloat(inset), animated: animated) {
      promise.resolve($0)
    }
  }

  private func getPosition(viewTag: Int, promise: Promise) {
    let position = appContext?.findView(withTag: viewTag, ofType: ExpoPdfMarkupView.self)?.getPosition()
    let result: [String: Any]? = position.map {
      ["page": $0.page, "point": ["x": Double($0.point.x), "y": Double($0.point.y)], "zoom": Double($0.zoom)]
    }
    promise.resolve(result as Any?)
  }

  private func restorePosition(viewTag: Int, position: [String: Any], options: [String: Any], promise: Promise) {
    guard let view = appContext?.findView(withTag: viewTag, ofType: ExpoPdfMarkupView.self),
          let page = Self.pageIndex(position["page"]), let point = Self.point(position["point"]),
          let zoom = position["zoom"] as? NSNumber else {
      promise.resolve(false)
      return
    }
    view.restorePosition(ViewPosition(page: page, point: point, zoom: CGFloat(zoom.doubleValue)),
                         animated: options["animated"] as? Bool ?? false) {
      promise.resolve($0)
    }
  }

  private static func pageIndex(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber else { return nil }
    return Int(exactly: number.doubleValue)
  }

  private static func point(_ value: Any?) -> AnnotationPoint? {
    guard let point = value as? [String: Any], let x = point["x"] as? NSNumber,
          let y = point["y"] as? NSNumber else { return nil }
    return AnnotationPoint(x: CGFloat(x.doubleValue), y: CGFloat(y.doubleValue))
  }
}
