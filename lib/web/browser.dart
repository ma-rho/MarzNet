/// What browsers can do that phones do in other ways. On a phone none of this
/// is there, and nothing asks for it.
library;

export 'browser_none.dart' if (dart.library.js_interop) 'browser_web.dart';
