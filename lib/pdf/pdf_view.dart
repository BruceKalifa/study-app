import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../core/pdf_ref.dart';
import 'pdf_store.dart';

/// PDF 한 영역을 그림으로 그린다 — 실제 앱은 pdfium(크롬과 같은 PDF 엔진), 테스트는 가짜.
abstract class PdfRasterizer {
  /// [doc] 의 [page](1부터) 쪽에서 [rect](포인트)를 1포인트당 [pxPerPt] 픽셀로 그린다.
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double pxPerPt);

  /// 지금 쓰는 것. 테스트에서 바꿔 끼운다.
  static PdfRasterizer current = PdfiumRasterizer();
}

class PdfiumRasterizer implements PdfRasterizer {
  final Map<String, Future<pdfrx.PdfDocument?>> _docs = {};
  bool _init = false;

  Future<pdfrx.PdfDocument?> _open(String doc) {
    final hit = _docs.remove(doc);
    if (hit != null) {
      _docs[doc] = hit; // 최근에 쓴 것을 뒤로
      return hit;
    }
    if (!_init) {
      _init = true;
      try {
        pdfrx.pdfrxFlutterInitialize();
      } catch (e) {
        debugPrint('pdfrx init: $e');
      }
    }
    final f = () async {
      final bytes = await PdfStore.instance?.bytes(doc);
      if (bytes == null) return null;
      try {
        return await pdfrx.PdfDocument.openData(bytes, sourceName: doc);
      } catch (e) {
        debugPrint('pdf $doc open failed: $e');
        return null;
      }
    }();
    _docs[doc] = f;
    while (_docs.length > 4) {
      final old = _docs.remove(_docs.keys.first);
      old?.then((d) => d?.dispose());
    }
    return f;
  }

  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double pxPerPt) async {
    final d = await _open(doc);
    if (d == null || page < 1 || page > d.pages.length) return null;
    final pg = d.pages[page - 1];
    final w = (rect.width * pxPerPt).round(), h = (rect.height * pxPerPt).round();
    if (w <= 0 || h <= 0) return null;
    final img = await pg.render(
      x: (rect.x0 * pxPerPt).round(),
      y: (rect.y0 * pxPerPt).round(),
      width: w,
      height: h,
      fullWidth: pg.width * pxPerPt,
      fullHeight: pg.height * pxPerPt,
    );
    if (img == null) return null;
    try {
      return await img.createImage();
    } finally {
      img.dispose();
    }
  }
}

/// 곧 볼 쪽을 미리 그려 두는 자리. 책을 넘길 때 빈 종이가 보이지 않게 한다.
/// 지금 쪽은 화면([PdfRegionView])이 그려서 넣어 주고, 그것이 다 뜬 뒤에 이웃 쪽을 하나씩 그린다.
/// 담아 두는 것은 [prepare] 에 적은 쪽뿐이다 (메모리).
class PdfPageCache {
  final Map<(String, int, PdfBox), (ui.Image, double)> _img = {};
  List<(String, int, PdfBox)> _now = const [], _next = const [];
  double _width = 0, _dpr = 1; // 쪽 하나의 화면 너비 (논리 픽셀)
  bool _busy = false, _closed = false;
  final Set<(String, int, PdfBox)> _bad = {};

  /// 지금 있는 그림. 받은 쪽이 dispose 한다.
  (ui.Image, double)? take(String doc, int page, PdfBox rect) {
    final hit = _img[(doc, page, rect)];
    return hit == null ? null : (hit.$1.clone(), hit.$2);
  }

  /// 화면이 지금 쪽을 그렸다. 확대해서 크게 그린 것은 담지 않는다.
  void put(String doc, int page, PdfBox rect, ui.Image image, double scale) {
    final key = (doc, page, rect);
    if (_closed || !_now.contains(key)) return;
    if (_img[key] == null || !_fits(key)) {
      if (scale > PdfRegionView.scaleFor(rect, _width, _dpr) * 1.3) return;
      _img.remove(key)?.$1.dispose();
      _img[key] = (image.clone(), scale);
    }
    _pump();
  }

  bool _fits((String, int, PdfBox) key) {
    final have = _img[key]?.$2, want = PdfRegionView.scaleFor(key.$3, _width, _dpr);
    return have != null && want <= have * 1.25 && want >= have / 3;
  }

  /// [now] 지금 보이는 쪽, [next] 이어서 준비할 쪽. 나머지는 버린다.
  void prepare(List<(String, int, PdfBox)> now, List<(String, int, PdfBox)> next, double width, double dpr) {
    _now = now;
    _next = next;
    _width = width;
    _dpr = dpr;
    for (final k in _img.keys.toList()) {
      if (!now.contains(k) && !next.contains(k)) _img.remove(k)!.$1.dispose();
    }
    _pump();
  }

  Future<void> _pump() async {
    if (_busy || _closed || _width <= 0 || !_now.every(_img.containsKey)) return;
    _busy = true;
    try {
      while (!_closed) {
        final key = _next.where((k) => !_fits(k) && !_bad.contains(k)).firstOrNull;
        if (key == null) break;
        final scale = PdfRegionView.scaleFor(key.$3, _width, _dpr);
        ui.Image? img;
        try {
          img = await PdfRasterizer.current.render(key.$1, key.$2, key.$3, scale);
        } catch (e) {
          debugPrint('pdf ahead: $e');
        }
        if (img == null) {
          _bad.add(key);
        } else if (_closed || !(_next.contains(key) || _now.contains(key))) {
          img.dispose();
        } else {
          _img.remove(key)?.$1.dispose();
          _img[key] = (img, scale);
        }
      }
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _closed = true;
    for (final (img, _) in _img.values) {
      img.dispose();
    }
    _img.clear();
  }
}

/// PDF 의 한 영역을 원본 그대로 — 화면에서 실제로 보이는 크기(확대 배율 포함)에 맞춰 다시 그려서 늘 선명하다.
/// 가로는 주어진 폭에 맞추고, 세로는 영역 비율대로.
class PdfRegionView extends StatefulWidget {
  const PdfRegionView({super.key, required this.doc, required this.page, required this.rect, this.overlay, this.cache});

  PdfRegionView.region(PdfRegion r, {Key? key, Widget? overlay})
      : this(key: key, doc: r.doc, page: r.page, rect: r.rect, overlay: overlay);

  final String doc;
  final int page;
  final PdfBox rect;

  /// 그림 위에 겹칠 것 (선지 누를 자리 등). 같은 크기로 깔린다.
  final Widget? overlay;

  /// 미리 그려 둔 그림이 있으면 그것으로 바로 시작한다 (넘겨 읽는 책).
  final PdfPageCache? cache;

  // 한 장의 최대 크기 — 아주 크게 확대해도 메모리를 다 쓰지 않게
  static const _maxSide = 4096.0;
  static const _maxPixels = 14e6;

  /// 화면에서 [width] (논리 픽셀) 너비로 보일 때 그릴 배율 (픽셀/포인트).
  static double scaleFor(PdfBox rect, double width, double dpr) => [
        width * dpr / rect.width,
        _maxSide / math.max(rect.width, rect.height),
        math.sqrt(_maxPixels / (rect.width * rect.height)),
      ].reduce(math.min);

  @override
  State<PdfRegionView> createState() => _PdfRegionViewState();
}

class _PdfRegionViewState extends State<PdfRegionView> {
  ui.Image? _img;
  double _scale = 0; // _img 를 그린 배율 (픽셀/포인트)
  bool _busy = false;
  bool _failed = false;
  Timer? _watch;
  int _seq = 0;

  // 막 그린 그림 몇 장 — 넘기면서 비친 문항이 넘긴 뒤에 하얗게 비었다 나오지 않게
  static final Map<String, (ui.Image, double)> _recent = {};
  static const _recentPixels = 12e6;
  String get _key => '${widget.doc}|${widget.page}|${widget.rect.x0},${widget.rect.y0},${widget.rect.x1},${widget.rect.y1}';

  void _takeRecent() {
    final had = _recent[_key];
    if (had == null) return;
    _img = had.$1.clone();
    _scale = had.$2;
  }

  void _keepRecent(ui.Image img, double scale) {
    _recent.remove(_key)?.$1.dispose();
    _recent[_key] = (img.clone(), scale);
    var sum = _recent.values.fold<int>(0, (n, e) => n + e.$1.width * e.$1.height);
    while (_recent.isNotEmpty && (_recent.length > 4 || sum > _recentPixels)) {
      final old = _recent.remove(_recent.keys.first)!.$1;
      sum -= old.width * old.height;
      old.dispose();
    }
  }

  void _ready() {
    final cache = widget.cache;
    if (cache == null) return _takeRecent();
    if (cache.take(widget.doc, widget.page, widget.rect) case (final img, final scale)) {
      _img = img;
      _scale = scale;
    }
  }

  @override
  void initState() {
    super.initState();
    _ready();
    // 확대·축소는 부모의 변환으로만 바뀌어 다시 그려지지 않을 수 있어, 가끔 화면 배율을 살핀다
    _watch = Timer.periodic(const Duration(milliseconds: 350), (_) => _check());
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void didUpdateWidget(PdfRegionView old) {
    super.didUpdateWidget(old);
    if (old.doc != widget.doc || old.page != widget.page || old.rect != widget.rect) {
      _seq++;
      _img?.dispose();
      _img = null;
      _scale = 0;
      _failed = false;
      _ready();
      WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    }
  }

  @override
  void dispose() {
    _watch?.cancel();
    _seq++;
    _img?.dispose();
    super.dispose();
  }

  /// 지금 화면에서 필요한 배율 (픽셀/포인트).
  double? _wanted() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.width <= 0) return null;
    final m = box.getTransformTo(null);
    final screen = m.getMaxScaleOnAxis() * box.size.width; // 논리 픽셀
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    return PdfRegionView.scaleFor(widget.rect, screen, dpr);
  }

  void _check() {
    if (!mounted || _busy || _failed) return;
    final want = _wanted();
    if (want == null || want <= 0) return;
    // 더 크게 보이면 다시, 훨씬 작아지면 메모리를 아끼려 다시
    if (_img != null && want <= _scale * 1.25 && want >= _scale / 3) return;
    _render(want);
  }

  Future<void> _render(double scale) async {
    _busy = true;
    final seq = ++_seq;
    try {
      final img = await PdfRasterizer.current.render(widget.doc, widget.page, widget.rect, scale);
      if (!mounted || seq != _seq) {
        img?.dispose();
        return;
      }
      if (img == null) {
        setState(() => _failed = _img == null);
        return;
      }
      setState(() {
        _img?.dispose();
        _img = img;
        _scale = scale;
      });
      final cache = widget.cache;
      cache == null ? _keepRecent(img, scale) : cache.put(widget.doc, widget.page, widget.rect, img, scale);
    } catch (e) {
      debugPrint('pdf render: $e');
      if (mounted && _img == null) setState(() => _failed = true);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final aspect = widget.rect.width / widget.rect.height;
    final img = _img;
    return AspectRatio(
      aspectRatio: aspect,
      child: Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: Colors.white),
        if (img != null)
          RawImage(image: img, fit: BoxFit.fill, filterQuality: FilterQuality.medium)
        else if (_failed)
          const Center(
            child: Text('원본 PDF 를 열 수 없어요 · 교재를 다시 받아 주세요',
                style: TextStyle(fontSize: 14, color: Color(0xFF8A90A0))),
          ),
        if (widget.overlay != null) widget.overlay!,
      ]),
    );
  }
}
