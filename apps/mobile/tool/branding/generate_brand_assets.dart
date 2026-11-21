// Generates LifePilot AI brand assets from the approved source artwork.
//
//   cd apps/mobile
//   dart run tool/branding/generate_brand_assets.dart
//   dart run flutter_launcher_icons
//   dart run flutter_native_splash:create
//
// Input (original, never modified):
//   assets/branding/lifepilot_icon_source.png  — Life Ascend Variant 3, 1254×1254,
//   a rounded-square icon on a white canvas.
//
// Outputs (generated):
//   lifepilot_icon_1024.png              full-bleed opaque master (iOS + legacy Android)
//   android_adaptive_background.png      gradient-only layer (108 dp canvas)
//   android_adaptive_foreground.png      symbol, white + alpha (also used as monochrome)
//   splash_symbol.png                    768 px symbol inside a soft circle (splash, ≤ API 30, iOS)
//   splash_symbol_android12.png          1152 px Android 12+ splash icon (visible circle = 768 px)
//
// Method — the artwork is not redrawn:
//   1. The white canvas is found by flood fill from the image border and removed.
//   2. The indigo background is modelled with a smooth cubic gradient fitted to
//      background-only pixels (symbol pixels excluded).
//   3. The white symbol is separated as white + alpha by un-mixing each pixel from the
//      modelled background: pixel = a·white + (1 − a)·background. Lavender shading is
//      reproduced exactly because it *is* white at partial alpha over indigo.
//   4. The recomposite (background + symbol) is compared with the source and the error
//      is printed, so the separation is verifiable.
//   5. Every output is produced by downscaling; nothing is upscaled.

import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;

const _dir = 'assets/branding';

/// Size of the icon tile relative to the 108 dp adaptive layer. Android shows only the
/// inner 72 dp (66.7%) through launcher masks; at 0.78 the sparkle, figure and arcs sit
/// inside the circular mask while the ribbon's tile-clipped end stays outside it.
const _tileScale = 0.78;

void main() {
  final source = img.decodePng(File('$_dir/lifepilot_icon_source.png').readAsBytesSync());
  if (source == null) _fail('Cannot decode the source PNG.');
  final w = source.width, h = source.height;
  stdout.writeln('Source: ${w}x$h');
  if (w != h || w < 1024) _fail('Source must be square and at least 1024 px (got ${w}x$h).');

  final r = List<double>.filled(w * h, 0), g = List<double>.filled(w * h, 0);
  final b = List<double>.filled(w * h, 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = source.getPixel(x, y);
      final i = y * w + x;
      r[i] = p.r.toDouble();
      g[i] = p.g.toDouble();
      b[i] = p.b.toDouble();
    }
  }

  // 1. White canvas: flood fill of near-white pixels connected to the border.
  final canvas = List<bool>.filled(w * h, false);
  final queue = <int>[];
  bool nearWhite(int i) => r[i] > 200 && g[i] > 200 && b[i] > 200;
  void seed(int x, int y) {
    final i = y * w + x;
    if (!canvas[i] && nearWhite(i)) {
      canvas[i] = true;
      queue.add(i);
    }
  }

  for (var x = 0; x < w; x++) {
    seed(x, 0);
    seed(x, h - 1);
  }
  for (var y = 0; y < h; y++) {
    seed(0, y);
    seed(w - 1, y);
  }
  while (queue.isNotEmpty) {
    final i = queue.removeLast();
    final x = i % w, y = i ~/ w;
    if (x > 0) seed(x - 1, y);
    if (x < w - 1) seed(x + 1, y);
    if (y > 0) seed(x, y - 1);
    if (y < h - 1) seed(x, y + 1);
  }
  // Grow by 3 px to absorb the anti-aliased tile edge (white blended into indigo).
  final canvasGrown = _dilate(canvas, w, h, 3);

  var x0 = w, y0 = h, x1 = 0, y1 = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (!canvas[y * w + x]) {
        x0 = math.min(x0, x);
        x1 = math.max(x1, x);
        y0 = math.min(y0, y);
        y1 = math.max(y1, y);
      }
    }
  }
  final tileW = x1 - x0 + 1, tileH = y1 - y0 + 1;
  final tile = math.max(tileW, tileH);
  final cx = (x0 + x1) / 2, cy = (y0 + y1) / 2;
  stdout.writeln(
    'Tile: x $x0..$x1, y $y0..$y1 (${tileW}x$tileH); '
    'canvas margins L$x0 T$y0 R${w - 1 - x1} B${h - 1 - y1}',
  );

  // Tile-normalised coordinates: u, v ∈ [0, 1] across the square tile.
  double uOf(num x) => (x - cx) / tile + 0.5;
  double vOf(num y) => (y - cy) / tile + 0.5;

  // 2. Background model fitted on background-only pixels.
  final symbolish = List<bool>.generate(w * h, (i) => g[i] > 95 || canvasGrown[i]);
  final exclude = _dilate(symbolish, w, h, 14);
  final samples = <List<double>>[];
  for (var y = y0; y <= y1; y += 3) {
    for (var x = x0; x <= x1; x += 3) {
      final i = y * w + x;
      if (!exclude[i]) samples.add([uOf(x), vOf(y), r[i], g[i], b[i]]);
    }
  }
  final model = _GradientModel.fit(samples);
  stdout.writeln(
    'Background model: ${samples.length} samples, RMS error '
    '${model.rms(samples).toStringAsFixed(2)} (0–255 scale)',
  );

  // 3. Symbol alpha by un-mixing from the background.
  final alpha = List<double>.filled(w * h, 0);
  for (var y = y0; y <= y1; y++) {
    for (var x = x0; x <= x1; x++) {
      final i = y * w + x;
      if (canvasGrown[i]) continue;
      final bg = model.at(uOf(x), vOf(y));
      final ar = (r[i] - bg[0]) / math.max(1, 255 - bg[0]);
      final ag = (g[i] - bg[1]) / math.max(1, 255 - bg[1]);
      final a = (ar + ag) / 2;
      // Small threshold removes residual gradient noise without touching soft glows.
      alpha[i] = ((a - 0.03) / 0.97).clamp(0.0, 1.0);
    }
  }

  // 4. Verify: recomposite inside the tile and compare with the source.
  var err = 0.0, n = 0, maxErr = 0.0;
  for (var y = y0 + 8; y <= y1 - 8; y += 2) {
    for (var x = x0 + 8; x <= x1 - 8; x += 2) {
      final i = y * w + x;
      if (canvasGrown[i]) continue;
      final bg = model.at(uOf(x), vOf(y));
      final a = alpha[i];
      for (var c = 0; c < 3; c++) {
        final orig = [r[i], g[i], b[i]][c];
        final comp = a * 255 + (1 - a) * bg[c];
        final d = (orig - comp).abs();
        err += d * d;
        maxErr = math.max(maxErr, d);
        n++;
      }
    }
  }
  stdout.writeln(
    'Recomposite vs source: RMS ${math.sqrt(err / n).toStringAsFixed(2)}, '
    'max ${maxErr.toStringAsFixed(0)} (0–255 scale)',
  );

  // Alpha lookup in tile-normalised coordinates (bilinear, 0 outside the tile).
  double alphaAt(double u, double v) {
    final fx = (u - 0.5) * tile + cx, fy = (v - 0.5) * tile + cy;
    if (fx < x0 || fy < y0 || fx > x1 || fy > y1) return 0;
    final ix = fx.floor(), iy = fy.floor();
    final tx = fx - ix, ty = fy - iy;
    double at(int x, int y) => (x < 0 || y < 0 || x >= w || y >= h) ? 0 : alpha[y * w + x];
    return at(ix, iy) * (1 - tx) * (1 - ty) +
        at(ix + 1, iy) * tx * (1 - ty) +
        at(ix, iy + 1) * (1 - tx) * ty +
        at(ix + 1, iy + 1) * tx * ty;
  }

  // Layers are rendered at native resolution and then downscaled (never upscaled).
  final layerNative = (tile / _tileScale).round();

  img.Image renderLayer({required bool foreground, double? circleRadius}) {
    final out = img.Image(width: layerNative, height: layerNative, numChannels: foreground ? 4 : 3);
    for (var y = 0; y < layerNative; y++) {
      for (var x = 0; x < layerNative; x++) {
        // Layer → tile coordinates (tile centred, scaled by _tileScale).
        final lu = (x + 0.5) / layerNative, lv = (y + 0.5) / layerNative;
        final u = (lu - 0.5) / _tileScale + 0.5, v = (lv - 0.5) / _tileScale + 0.5;
        if (foreground) {
          var a = alphaAt(u, v);
          if (circleRadius != null) {
            final d = math.sqrt(math.pow(lu - 0.5, 2) + math.pow(lv - 0.5, 2));
            a *= _smoothFalloff(d, circleRadius * 0.9, circleRadius);
          }
          out.setPixelRgba(x, y, 255, 255, 255, (a * 255).round());
        } else {
          final c = model.at(u, v);
          out.setPixelRgb(x, y, c[0].round(), c[1].round(), c[2].round());
        }
      }
    }
    return out;
  }

  img.Image down(img.Image image, int size) =>
      img.copyResize(image, width: size, height: size, interpolation: img.Interpolation.average);

  // 5a. Full-bleed opaque master: the source tile, with the white canvas corners
  // filled by growing the tile's own edge colours outward (onion-peel fill), so the
  // corners continue the real gradient without a seam.
  final mr = List<double>.filled(tile * tile, 0), mg = List<double>.filled(tile * tile, 0);
  final mb = List<double>.filled(tile * tile, 0);
  final known = List<bool>.filled(tile * tile, false);
  for (var y = 0; y < tile; y++) {
    for (var x = 0; x < tile; x++) {
      final sx = (x - tile / 2 + cx).round(), sy = (y - tile / 2 + cy).round();
      if (sx < 0 || sy < 0 || sx >= w || sy >= h || canvasGrown[sy * w + sx]) continue;
      final i = sy * w + sx, j = y * tile + x;
      mr[j] = r[i];
      mg[j] = g[i];
      mb[j] = b[i];
      known[j] = true;
    }
  }
  var frontier = [
    for (var j = 0; j < tile * tile; j++)
      if (!known[j]) j,
  ];
  while (frontier.isNotEmpty) {
    final next = <int>[];
    final fill = <int, List<double>>{};
    for (final j in frontier) {
      final x = j % tile, y = j ~/ tile;
      var sr = 0.0, sg = 0.0, sb = 0.0, count = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= tile || ny >= tile) continue;
          final k = ny * tile + nx;
          if (!known[k]) continue;
          sr += mr[k];
          sg += mg[k];
          sb += mb[k];
          count++;
        }
      }
      if (count == 0) {
        next.add(j);
      } else {
        fill[j] = [sr / count, sg / count, sb / count];
      }
    }
    if (fill.isEmpty) break;
    fill.forEach((j, c) {
      mr[j] = c[0];
      mg[j] = c[1];
      mb[j] = c[2];
      known[j] = true;
    });
    frontier = next;
  }
  final master = img.Image(width: tile, height: tile);
  for (var j = 0; j < tile * tile; j++) {
    master.setPixelRgb(j % tile, j ~/ tile, mr[j].round(), mg[j].round(), mb[j].round());
  }
  _save('lifepilot_icon_1024.png', down(master, 1024));

  // 5b. Android adaptive layers (1024 px = 108 dp canvas).
  final fg = renderLayer(foreground: true);
  _save('android_adaptive_foreground.png', down(fg, 1024));
  _save('android_adaptive_background.png', down(renderLayer(foreground: false), 1024));

  // 5c. Splash: symbol inside the Android 12 visible circle (radius 1/3 of the canvas),
  // softly faded at the edge so the ribbon never ends in a hard cut.
  final splash = renderLayer(foreground: true, circleRadius: 1 / 3);
  final splash1152 = down(splash, 1152);
  _save('splash_symbol_android12.png', splash1152);
  _save('splash_symbol.png', img.copyCrop(splash1152, x: 192, y: 192, width: 768, height: 768));

  // Mask safety report: how far key elements reach from the centre of the layer.
  // The circular launcher mask shows radius 0.3333 of the 108 dp canvas.
  double reach(bool Function(double u, double v) region) {
    var maxD = 0.0;
    for (var y = y0; y <= y1; y += 2) {
      for (var x = x0; x <= x1; x += 2) {
        final u = uOf(x), v = vOf(y);
        if (!region(u, v) || alpha[y * w + x] < 0.5) continue;
        final d = math.sqrt(math.pow(u - 0.5, 2) + math.pow(v - 0.5, 2)) * _tileScale;
        maxD = math.max(maxD, d);
      }
    }
    return maxD;
  }

  final sparkle = reach((u, v) => u > 0.65 && v < 0.36);
  final figure = reach((u, v) => u > 0.28 && u < 0.75 && v > 0.28 && v < 0.62);
  stdout.writeln(
    'Mask check (circle radius 0.333): sparkle reaches ${sparkle.toStringAsFixed(3)}, '
    'figure ${figure.toStringAsFixed(3)} '
    '→ ${sparkle <= 1 / 3 && figure <= 1 / 3 ? 'inside' : 'CLIPPED'}',
  );
}

double _smoothFalloff(double d, double inner, double outer) {
  if (d <= inner) return 1;
  if (d >= outer) return 0;
  final t = (d - inner) / (outer - inner);
  return 1 - t * t * (3 - 2 * t);
}

List<bool> _dilate(List<bool> mask, int w, int h, int radius) {
  // Separable square dilation: rows then columns.
  final rows = List<bool>.filled(w * h, false);
  for (var y = 0; y < h; y++) {
    var last = -1 << 30;
    for (var x = 0; x < w; x++) {
      if (mask[y * w + x]) last = x;
      if (x - last <= radius) rows[y * w + x] = true;
    }
    last = 1 << 30;
    for (var x = w - 1; x >= 0; x--) {
      if (mask[y * w + x]) last = x;
      if (last - x <= radius) rows[y * w + x] = true;
    }
  }
  final out = List<bool>.filled(w * h, false);
  for (var x = 0; x < w; x++) {
    var last = -1 << 30;
    for (var y = 0; y < h; y++) {
      if (rows[y * w + x]) last = y;
      if (y - last <= radius) out[y * w + x] = true;
    }
    last = 1 << 30;
    for (var y = h - 1; y >= 0; y--) {
      if (rows[y * w + x]) last = y;
      if (last - y <= radius) out[y * w + x] = true;
    }
  }
  return out;
}

void _save(String name, img.Image image) {
  File('$_dir/$name').writeAsBytesSync(img.encodePng(image, level: 9));
  stdout.writeln(
    'Wrote $_dir/$name (${image.width}x${image.height}, '
    '${image.numChannels == 4 ? 'RGBA' : 'RGB'})',
  );
}

Never _fail(String message) {
  stderr.writeln('ERROR: $message');
  exit(1);
}

/// Per-channel cubic surface in (u, v): 1, u, v, uv, u², v², u²v, uv², u³, v³.
class _GradientModel {
  _GradientModel(this.k);

  final List<List<double>> k; // [channel][10]

  static const _n = 10;

  static List<double> _terms(double u, double v) => [
    1,
    u,
    v,
    u * v,
    u * u,
    v * v,
    u * u * v,
    u * v * v,
    u * u * u,
    v * v * v,
  ];

  factory _GradientModel.fit(List<List<double>> samples) {
    final coeffs = <List<double>>[];
    for (var c = 0; c < 3; c++) {
      final a = List.generate(_n, (_) => List<double>.filled(_n, 0));
      final rhs = List<double>.filled(_n, 0);
      for (final s in samples) {
        final t = _terms(s[0], s[1]);
        for (var i = 0; i < _n; i++) {
          rhs[i] += t[i] * s[2 + c];
          for (var j = 0; j < _n; j++) {
            a[i][j] += t[i] * t[j];
          }
        }
      }
      coeffs.add(_solve(a, rhs));
    }
    return _GradientModel(coeffs);
  }

  List<double> at(double u, double v) {
    final t = _terms(u, v);
    return [
      for (var c = 0; c < 3; c++)
        [for (var i = 0; i < _n; i++) k[c][i] * t[i]].reduce((a, b) => a + b).clamp(0, 255),
    ];
  }

  double rms(List<List<double>> samples) {
    var sum = 0.0;
    for (final s in samples) {
      final p = at(s[0], s[1]);
      for (var c = 0; c < 3; c++) {
        sum += math.pow(p[c] - s[2 + c], 2);
      }
    }
    return math.sqrt(sum / (samples.length * 3));
  }

  static List<double> _solve(List<List<double>> a, List<double> b) {
    final n = b.length;
    for (var p = 0; p < n; p++) {
      var max = p;
      for (var i = p + 1; i < n; i++) {
        if (a[i][p].abs() > a[max][p].abs()) max = i;
      }
      final t = a[p];
      a[p] = a[max];
      a[max] = t;
      final tb = b[p];
      b[p] = b[max];
      b[max] = tb;
      for (var i = p + 1; i < n; i++) {
        final f = a[i][p] / a[p][p];
        b[i] -= f * b[p];
        for (var j = p; j < n; j++) {
          a[i][j] -= f * a[p][j];
        }
      }
    }
    final x = List<double>.filled(n, 0);
    for (var i = n - 1; i >= 0; i--) {
      var s = b[i];
      for (var j = i + 1; j < n; j++) {
        s -= a[i][j] * x[j];
      }
      x[i] = s / a[i][i];
    }
    return x;
  }
}
