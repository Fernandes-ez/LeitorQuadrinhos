import 'dart:js_interop';

@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external bool? get fullscreenEnabled;
  external JSObject? get fullscreenElement;
  external _Element get documentElement;
  external JSPromise<JSAny?> exitFullscreen();
}

extension type _Element(JSObject _) implements JSObject {
  external JSPromise<JSAny?> requestFullscreen();
}

/// O Safari do iPhone, por exemplo, não oferece tela cheia a páginas.
bool get supportsFullscreen => _document.fullscreenEnabled ?? false;

Future<void> toggleFullscreen() async {
  try {
    if (_document.fullscreenElement != null) {
      await _document.exitFullscreen().toDart;
    } else {
      await _document.documentElement.requestFullscreen().toDart;
    }
  } catch (_) {
    // O navegador pode recusar; a leitura segue na janela.
  }
}
