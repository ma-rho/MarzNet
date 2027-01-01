import 'dart:math' as math;
import 'dart:typed_data';

/// A sound as plain numbers from -1 to 1, one list for each side.
class SoundSamples {
  const SoundSamples({required this.sides, required this.rate});

  final List<Float32List> sides;

  /// How many there are in a second.
  final int rate;

  int get count => sides.first.length;
  Duration get length => Duration(milliseconds: (count * 1000 / rate).round());

  /// How loud each of [bars] equal parts is, up to 100.
  List<int> shape(int bars) {
    final side = sides.first, loud = Float64List(bars);
    // Not every one is looked at, as a long track has millions.
    final step = math.max(1, count ~/ (bars * 400));
    for (var i = 0; i < count; i += step) {
      final bar = math.min(bars - 1, i * bars ~/ count);
      loud[bar] = math.max(loud[bar], side[i].abs());
    }
    final most = loud.fold(0.0, math.max);
    return [for (final one in loud) most == 0 ? 2 : math.max(2, (one / most * 100).round())];
  }

  /// From [start] to [end] as a WAV file.
  Uint8List toWav(Duration start, Duration end) {
    int at(Duration time) => (time.inMicroseconds * rate / 1000000).round().clamp(0, count);
    final from = at(start), frames = math.max(0, at(end) - from);
    final channels = sides.length, size = frames * channels * 2;
    final file = ByteData(44 + size);
    void words(int offset, String text) {
      for (var i = 0; i < text.length; i++) {
        file.setUint8(offset + i, text.codeUnitAt(i));
      }
    }

    words(0, 'RIFF');
    file.setUint32(4, 36 + size, Endian.little);
    words(8, 'WAVEfmt ');
    file
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, channels, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate * channels * 2, Endian.little)
      ..setUint16(32, channels * 2, Endian.little)
      ..setUint16(34, 16, Endian.little);
    words(36, 'data');
    file.setUint32(40, size, Endian.little);
    var offset = 44;
    for (var i = from; i < from + frames; i++) {
      for (final side in sides) {
        file.setInt16(offset, (side[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
        offset += 2;
      }
    }
    return file.buffer.asUint8List();
  }
}
