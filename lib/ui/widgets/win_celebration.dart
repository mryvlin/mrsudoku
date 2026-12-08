import 'dart:math';

import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:flame/particles.dart';
import 'package:flutter/material.dart';

import '../../models/board.dart';

/// Shows a fireworks show made of the solved board's digits as a full-screen
/// overlay when the player solves the puzzle: digits launch from their cells
/// like rockets, trailing sparks, and burst at the top into sparks and small
/// copies of themselves that fall away. This is the one spot in the app where
/// Flame earns its keep over plain Flutter widgets.
///
/// [boardRect] must be the board's on-screen rect in global coordinates
/// (e.g. from a `RenderBox.localToGlobal` on the board widget) so each rocket
/// starts exactly where its digit was showing on screen.
void showWinCelebration(
  BuildContext context, {
  required Board board,
  required Rect boardRect,
}) {
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  // Created once, outside the builder: the overlay rebuilds this entry on
  // e.g. route changes, and a fresh game per rebuild replayed the show over
  // the Home screen after leaving the game quickly.
  final game = _FireworksGame(
    board: board,
    boardRect: boardRect,
    onFinished: () => entry.mounted ? entry.remove() : null,
  );
  entry = OverlayEntry(
    builder: (context) => IgnorePointer(child: GameWidget(game: game)),
  );
  overlay.insert(entry);
}

const _gravity = 900.0; // px/s², shared by rockets and falling burst debris

const _colors = [
  Colors.amber,
  Colors.pinkAccent,
  Colors.lightBlueAccent,
  Colors.greenAccent,
  Colors.deepPurpleAccent,
  Colors.orangeAccent,
  Colors.white,
];

class _FireworksGame extends FlameGame {
  final Board board;
  final Rect boardRect;
  final VoidCallback onFinished;
  final Random _random = Random();
  bool _spawned = false;

  /// The real board stays visible under the overlay, so only a sample of its
  /// digits needs to launch - keeps the cost the same on Gattai-8's 576 cells
  /// as on a classic board.
  static const _maxRockets = 40;

  /// Rockets launch spread over this window, so it reads as a show, not a
  /// single blast.
  static const _launchWindow = 1.4;

  _FireworksGame({required this.board, required this.boardRect, required this.onFinished});

  // GameWidget paints its background with this color, and the default is
  // opaque black - which would black out the board and win dialog.
  @override
  Color backgroundColor() => const Color(0x00000000);

  @override
  void onGameResize(Vector2 size) {
    super.onGameResize(size);
    if (_spawned || size.x == 0) return;
    _spawned = true;
    _launchAll();
  }

  void _launchAll() {
    final shape = board.shape;
    final cellSize = boardRect.width / shape.width;
    final cells = [
      for (final (row, col) in shape.activeCells)
        if (board.cellAt(row, col).value != 0) (row, col),
    ]..shuffle(_random);
    final launched = cells.take(_maxRockets).toList();
    // Small cells on zoomed-out multi-grid boards would make tiny rockets.
    final fontSize = max(cellSize * 0.6, 22.0);

    for (var i = 0; i < launched.length; i++) {
      final (row, col) = launched[i];
      final start = Vector2(boardRect.left + (col + 0.5) * cellSize, boardRect.top + (row + 0.5) * cellSize);
      // Burst somewhere in the upper part of the screen, at least 150px up.
      final apexY = min(size.y * (0.12 + _random.nextDouble() * 0.3), start.y - 150);
      final rocket = _Rocket(
        digit: board.cellAt(row, col).value,
        color: _colors[_random.nextInt(_colors.length)],
        fontSize: fontSize,
        random: _random,
        position: start,
        velocity: Vector2(
          (_random.nextDouble() - 0.5) * 120,
          -sqrt(2 * _gravity * (start.y - apexY)),
        ),
      );
      final delay = _launchWindow * i / launched.length;
      add(TimerComponent(period: delay + 0.001, removeOnFinish: true, onTick: () => add(rocket)));
    }

    // Last launch + longest climb (~1s on a tall screen) + burst lifetime.
    Future<void>.delayed(const Duration(milliseconds: 4000), onFinished);
  }
}

/// One digit flying up like a firework rocket, trailing sparks, until it
/// reaches its apex and bursts.
class _Rocket extends PositionComponent with HasGameReference<_FireworksGame> {
  final int digit;
  final Color color;
  final Random random;
  final Vector2 velocity;
  final TextPaint _textPaint;
  double _sinceSpark = 0;

  _Rocket({
    required this.digit,
    required this.color,
    required double fontSize,
    required this.random,
    required this.velocity,
    required Vector2 position,
  })  : _textPaint = TextPaint(
          style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w800, color: color),
        ),
        super(position: position, anchor: Anchor.center);

  @override
  void update(double dt) {
    super.update(dt);
    velocity.y += _gravity * dt;
    position += velocity * dt;
    angle = sin(position.y / 40) * 0.25; // slight wobble on the way up

    _sinceSpark += dt;
    while (_sinceSpark > 0.02) {
      _sinceSpark -= 0.02;
      game.add(ParticleSystemComponent(position: position.clone(), particle: _trailSpark()));
    }

    if (velocity.y >= 0) {
      game.add(ParticleSystemComponent(position: position.clone(), particle: _burst()));
      removeFromParent();
    }
  }

  @override
  void render(Canvas canvas) => _textPaint.render(canvas, '$digit', Vector2.zero(), anchor: Anchor.center);

  /// A short-lived ember drifting down behind the rocket.
  Particle _trailSpark() {
    final radius = 1.2 + random.nextDouble() * 1.8;
    final lifespan = 0.35 + random.nextDouble() * 0.2;
    return AcceleratedParticle(
      lifespan: lifespan,
      speed: Vector2((random.nextDouble() - 0.5) * 60, 40 + random.nextDouble() * 60),
      child: _fadingDot(radius, Color.lerp(color, Colors.white, 0.5)!, lifespan),
    );
  }

  /// Sparks plus small copies of the digit, flung out in a ring and falling.
  Particle _burst() {
    final sparks = Particle.generate(
      count: 36,
      lifespan: 1.1,
      generator: (i) => AcceleratedParticle(
        speed: _ringVelocity(i, 36, 160, 340),
        acceleration: Vector2(0, _gravity * 0.35),
        child: _fadingDot(1.5 + random.nextDouble() * 2, random.nextBool() ? color : Colors.white, 1.1),
      ),
    );
    final miniPaint = TextPaint(
      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color),
    );
    final minis = Particle.generate(
      count: 6,
      lifespan: 1.2,
      generator: (i) => AcceleratedParticle(
        speed: _ringVelocity(i, 6, 120, 220),
        acceleration: Vector2(0, _gravity * 0.4),
        // Shrinks instead of fading: a per-frame alpha would re-layout text.
        child: ComputedParticle(lifespan: 1.2, renderer: (canvas, p) {
          final s = 1 - p.progress;
          canvas.save();
          canvas.scale(s, s);
          miniPaint.render(canvas, '$digit', Vector2.zero(), anchor: Anchor.center);
          canvas.restore();
        }),
      ),
    );
    // Its own lifespan must cover the longest child, or it cuts them short.
    return ComposedParticle(lifespan: 1.2, applyLifespanToChildren: false, children: [sparks, minis]);
  }

  Vector2 _ringVelocity(int i, int count, double minSpeed, double maxSpeed) {
    final a = 2 * pi * i / count + random.nextDouble() * 0.3;
    final speed = minSpeed + random.nextDouble() * (maxSpeed - minSpeed);
    return Vector2(cos(a), sin(a)) * speed;
  }

  static Particle _fadingDot(double radius, Color color, double lifespan) {
    final paint = Paint();
    return ComputedParticle(lifespan: lifespan, renderer: (canvas, p) {
      paint.color = color.withValues(alpha: 1 - p.progress);
      canvas.drawCircle(Offset.zero, radius, paint);
    });
  }
}
