// Weekly progress card + full-progress bottom sheet shown on the home
// dashboard. Mirrors the prototype's ProgressPillModule + ProgressSheet,
// but driven by real trip data from sqflite — no mock numbers.
//
// Data shape: callers pass in a list of trips (the same rows
// DatabaseHelper.getTrips returns). The widget computes weighted weekly
// averages, the prior-week delta, the sparkline points, the trip-day
// streak, and behaviour-event deltas — all in pure Dart, no async.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/theme.dart';

// Brand palette pulled from the prototype's `shared.jsx` so the card
// shares vocabulary with the welcome cinematic sitting beside it.
const Color _surface = Color(0xFF0A0A0A);
const Color _hairline = Color(0xFF242426);
const Color _good = Color(0xFF30D158);
const Color _bad = Color(0xFFFF453A);

// ── Computed weekly snapshot ─────────────────────────────────────────────

class WeeklyProgress {
  /// Distance-weighted average score over the last 7 days. 0 if no trips.
  final int weekScore;

  /// Same metric for days 8-14, used to derive the delta. 0 if no trips.
  final int prevWeekScore;

  /// 7-element list of daily distance-weighted averages, oldest first.
  /// Days with no trips carry null so the spark renderer can skip them.
  final List<int?> dailyScores;
  final List<int?> prevDailyScores;

  /// Consecutive days (counting back from today) with at least one trip.
  final int streak;

  /// Behaviour-event totals — current week.
  final int harshBraking;
  final int harshAccel;
  final int sharpTurns;

  /// Same totals for the prior week, for delta arrows.
  final int prevHarshBraking;
  final int prevHarshAccel;
  final int prevSharpTurns;

  /// True if there's no trip data at all, so callers can show an empty state.
  final bool isEmpty;

  WeeklyProgress({
    required this.weekScore,
    required this.prevWeekScore,
    required this.dailyScores,
    required this.prevDailyScores,
    required this.streak,
    required this.harshBraking,
    required this.harshAccel,
    required this.sharpTurns,
    required this.prevHarshBraking,
    required this.prevHarshAccel,
    required this.prevSharpTurns,
    required this.isEmpty,
  });

  /// Score - 80 (default goal). Negative means below goal.
  int get goalDelta => weekScore - 80;

  int get scoreDelta => weekScore - prevWeekScore;
}

WeeklyProgress computeWeekly(List<Map<String, dynamic>> trips) {
  if (trips.isEmpty) {
    return WeeklyProgress(
      weekScore: 0,
      prevWeekScore: 0,
      dailyScores: List.filled(7, null),
      prevDailyScores: List.filled(7, null),
      streak: 0,
      harshBraking: 0,
      harshAccel: 0,
      sharpTurns: 0,
      prevHarshBraking: 0,
      prevHarshAccel: 0,
      prevSharpTurns: 0,
      isEmpty: true,
    );
  }

  // Anchor everything to "today, midnight" so days are aligned with the
  // user's calendar, not relative offsets.
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  // Bucket per day-offset (0 = today, 1 = yesterday, …). We compute
  // weighted-by-distance averages per bucket.
  final scoreNum = List<double>.filled(14, 0); // sum(score * distance)
  final scoreDen = List<double>.filled(14, 0); // sum(distance)
  final scoreUnweighted = List<int>.filled(14, 0); // fallback sum
  final scoreCount = List<int>.filled(14, 0);
  var braking = 0, accel = 0, turns = 0;
  var prevBraking = 0, prevAccel = 0, prevTurns = 0;
  final daysWithTrips = <DateTime>{};

  for (final r in trips) {
    final iso = r['date'] as String?;
    if (iso == null) continue;
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) continue;
    final day = DateTime(parsed.year, parsed.month, parsed.day);
    final offset = today.difference(day).inDays;
    if (offset < 0 || offset >= 14) continue;

    final score = (r['score'] as int?) ?? 0;
    final dist = (r['distance_km'] as double?) ?? 0.0;
    scoreNum[offset] += score * dist;
    scoreDen[offset] += dist;
    scoreUnweighted[offset] += score;
    scoreCount[offset] += 1;

    final hb = (r['harsh_braking'] as int?) ?? 0;
    final ha = (r['harsh_accel'] as int?) ?? 0;
    final st = (r['sharp_turns'] as int?) ?? 0;
    if (offset < 7) {
      braking += hb;
      accel += ha;
      turns += st;
    } else {
      prevBraking += hb;
      prevAccel += ha;
      prevTurns += st;
    }
    daysWithTrips.add(day);
  }

  int? bucketAvg(int offset) {
    if (scoreCount[offset] == 0) return null;
    if (scoreDen[offset] > 0.01) {
      return (scoreNum[offset] / scoreDen[offset]).round();
    }
    return (scoreUnweighted[offset] / scoreCount[offset]).round();
  }

  // Weekly weighted averages, with unweighted fallback for the empty case.
  double weekNum = 0, weekDen = 0;
  int weekUnweighted = 0, weekCount = 0;
  for (var i = 0; i < 7; i++) {
    weekNum += scoreNum[i];
    weekDen += scoreDen[i];
    weekUnweighted += scoreUnweighted[i];
    weekCount += scoreCount[i];
  }
  double prevNum = 0, prevDen = 0;
  int prevUnweighted = 0, prevCount = 0;
  for (var i = 7; i < 14; i++) {
    prevNum += scoreNum[i];
    prevDen += scoreDen[i];
    prevUnweighted += scoreUnweighted[i];
    prevCount += scoreCount[i];
  }

  int weekScore = 0;
  if (weekCount > 0) {
    weekScore = weekDen > 0.01
        ? (weekNum / weekDen).round()
        : (weekUnweighted / weekCount).round();
  }
  int prevWeekScore = 0;
  if (prevCount > 0) {
    prevWeekScore = prevDen > 0.01
        ? (prevNum / prevDen).round()
        : (prevUnweighted / prevCount).round();
  }

  // Daily lists — oldest day first so the chart reads left→right.
  final daily = List<int?>.generate(7, (i) => bucketAvg(6 - i));
  final prevDaily = List<int?>.generate(7, (i) => bucketAvg(13 - i));

  // Streak: walk back from today, count days with a trip.
  var streak = 0;
  for (var i = 0; i < 60; i++) {
    final d = today.subtract(Duration(days: i));
    if (daysWithTrips.contains(d)) {
      streak += 1;
    } else if (i == 0) {
      // No trip today is fine — streaks usually count yesterday and back.
      continue;
    } else {
      break;
    }
  }

  return WeeklyProgress(
    weekScore: weekScore,
    prevWeekScore: prevWeekScore,
    dailyScores: daily,
    prevDailyScores: prevDaily,
    streak: streak,
    harshBraking: braking,
    harshAccel: accel,
    sharpTurns: turns,
    prevHarshBraking: prevBraking,
    prevHarshAccel: prevAccel,
    prevSharpTurns: prevTurns,
    isEmpty: weekCount == 0 && prevCount == 0,
  );
}

// ── Card on the home dashboard ───────────────────────────────────────────

class WeeklyProgressCard extends StatelessWidget {
  final WeeklyProgress data;
  final VoidCallback? onTap;

  /// Optional long-press handler. When provided, the card surfaces a small
  /// popup so the user can dismiss the module from the dashboard.
  final VoidCallback? onHide;

  const WeeklyProgressCard({
    super.key,
    required this.data,
    this.onTap,
    this.onHide,
  });

  Future<void> _showHideMenu(BuildContext context) async {
    if (onHide == null) return;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final box = context.findRenderObject() as RenderBox;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        topLeft.dx + box.size.width - 200,
        topLeft.dy + box.size.height,
        topLeft.dx + box.size.width,
        topLeft.dy + box.size.height + 100,
      ),
      color: cardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      items: [
        PopupMenuItem(
          value: 'hide',
          child: Row(
            children: [
              Icon(Icons.visibility_off_rounded, size: 18, color: labelText),
              const SizedBox(width: 10),
              Text(
                t('Hide weekly progress'),
                style: GoogleFonts.inter(
                  fontSize: 14,
                  color: primaryText,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (picked == 'hide') onHide!();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onHide == null ? null : () => _showHideMenu(context),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: card2Bg, width: 0.5),
          ),
          child: Row(
            children: [
              Expanded(child: _scoreColumn()),
              const SizedBox(width: 14),
              SizedBox(
                width: 96,
                height: 36,
                child: _Sparkline(points: data.dailyScores),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: labelText, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scoreColumn() {
    final delta = data.scoreDelta;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          t('THIS WEEK'),
          style: GoogleFonts.inter(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2,
            color: labelText,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '${data.weekScore}',
              style: GoogleFonts.inter(
                fontSize: 26,
                fontWeight: FontWeight.w300,
                letterSpacing: -0.8,
                height: 1.0,
                color: primaryText,
              ),
            ),
            const SizedBox(width: 8),
            if (data.prevWeekScore > 0)
              Text(
                delta == 0 ? '—' : (delta > 0 ? '+$delta' : '$delta'),
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: delta == 0 ? labelText : (delta > 0 ? _good : _bad),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// ── Sparkline ────────────────────────────────────────────────────────────

class _Sparkline extends StatelessWidget {
  final List<int?> points;
  const _Sparkline({required this.points});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _SparklinePainter(points: points));
  }
}

class _SparklinePainter extends CustomPainter {
  final List<int?> points;
  _SparklinePainter({required this.points});

  @override
  void paint(Canvas canvas, Size size) {
    if (points.where((p) => p != null).isEmpty) return;
    // Anchor to a fixed score range so the graph is calibrated to "good vs
    // not", not to the spread of this week's points.
    const minScore = 50.0;
    const maxScore = 100.0;
    Offset point(int i, int v) {
      final x = points.length == 1 ? size.width / 2 : (i / (points.length - 1)) * size.width;
      final y = size.height -
          ((v.clamp(minScore, maxScore) - minScore) /
                  (maxScore - minScore)) *
              size.height;
      return Offset(x, y);
    }

    final path = Path();
    var started = false;
    Offset? lastPoint;
    for (var i = 0; i < points.length; i++) {
      final v = points[i];
      if (v == null) continue;
      final p = point(i, v);
      if (!started) {
        path.moveTo(p.dx, p.dy);
        started = true;
      } else {
        path.lineTo(p.dx, p.dy);
      }
      lastPoint = p;
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = brandSaffron
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    if (lastPoint != null) {
      canvas.drawCircle(
        lastPoint,
        2.5,
        Paint()..color = brandSaffron,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter old) => old.points != points;
}

// ── Bottom sheet ─────────────────────────────────────────────────────────

void showWeeklyProgressSheet(BuildContext context, WeeklyProgress data) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => WeeklyProgressSheet(data: data),
  );
}

class WeeklyProgressSheet extends StatelessWidget {
  final WeeklyProgress data;
  const WeeklyProgressSheet({super.key, required this.data});

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return t('Good morning');
    if (h < 17) return t('Good afternoon');
    return t('Good evening');
  }

  String _headline(int delta) {
    if (data.isEmpty) {
      return t("Take your first trip to see your weekly trend.");
    }
    if (data.prevWeekScore == 0) {
      return t("Welcome — this is your first week.");
    }
    if (delta > 2) return t("You're driving smoother than last week.");
    if (delta < -2) return t("This week needs a steadier hand.");
    return t("Holding steady from last week.");
  }

  @override
  Widget build(BuildContext context) {
    final delta = data.scoreDelta;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.92,
      builder: (_, scrollCtrl) {
        return Container(
          decoration: BoxDecoration(
            color: appBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            border: Border(top: BorderSide(color: _hairline)),
          ),
          child: ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
            children: [
              // Drag handle.
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: _hairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                _greeting(),
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: labelText,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _headline(delta),
                style: GoogleFonts.inter(
                  fontSize: 28,
                  fontWeight: FontWeight.w200,
                  letterSpacing: -1.0,
                  height: 1.1,
                  color: primaryText,
                ),
              ),
              const SizedBox(height: 20),
              _trendCard(delta),
              const SizedBox(height: 10),
              if (!data.isEmpty) _streakAndGoal(),
              if (!data.isEmpty) const SizedBox(height: 18),
              if (!data.isEmpty) _coachNote(delta),
              if (!data.isEmpty) const SizedBox(height: 16),
              if (!data.isEmpty) _deltasList(),
            ],
          ),
        );
      },
    );
  }

  Widget _trendCard(int delta) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _hairline, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                t('THIS WEEK'),
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.4,
                  color: labelText,
                ),
              ),
              const Spacer(),
              if (data.prevWeekScore > 0)
                Text(
                  delta == 0
                      ? '—'
                      : (delta > 0
                          ? '+$delta ${t('vs last week')}'
                          : '$delta ${t('vs last week')}'),
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: delta == 0 ? labelText : (delta > 0 ? _good : _bad),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                data.isEmpty ? '—' : '${data.weekScore}',
                style: GoogleFonts.inter(
                  fontSize: 52,
                  fontWeight: FontWeight.w200,
                  letterSpacing: -2.0,
                  height: 1.0,
                  color: primaryText,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  t('avg / 100'),
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: labelText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 130,
            child: CustomPaint(
              size: Size.infinite,
              painter: _TrendChartPainter(
                current: data.dailyScores,
                previous: data.prevDailyScores,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: _dayLabels(),
          ),
        ],
      ),
    );
  }

  List<Widget> _dayLabels() {
    final today = DateTime.now();
    return List.generate(7, (i) {
      final day = today.subtract(Duration(days: 6 - i));
      const labels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
      // Use ISO weekday (1=Mon..7=Sun) → 0..6 index for the labels above.
      final idx = (day.weekday - 1) % 7;
      final isToday = i == 6;
      return SizedBox(
        width: 14,
        child: Text(
          labels[idx],
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: isToday ? FontWeight.w500 : FontWeight.w400,
            color: isToday ? primaryText : labelText,
          ),
        ),
      );
    });
  }

  Widget _streakAndGoal() {
    final goalDelta = data.goalDelta;
    final atGoal = goalDelta >= 0;
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
            decoration: BoxDecoration(
              color: _surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _hairline, width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '${data.streak}',
                      style: GoogleFonts.inter(
                        fontSize: 26,
                        fontWeight: FontWeight.w300,
                        letterSpacing: -1.0,
                        color: brandSaffron,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      t('day streak'),
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: labelText,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: List.generate(
                    math.min(data.streak.clamp(1, 12), 12),
                    (i) => Expanded(
                      child: Container(
                        height: 8,
                        margin: EdgeInsets.only(right: i == 11 ? 0 : 2),
                        decoration: BoxDecoration(
                          color: brandSaffron
                              .withValues(alpha: 0.35 + (i / 18.0)),
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
            decoration: BoxDecoration(
              color: _surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _hairline, width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('WEEKLY GOAL'),
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.2,
                    color: labelText,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '${data.weekScore}',
                      style: GoogleFonts.inter(
                        fontSize: 22,
                        fontWeight: FontWeight.w300,
                        letterSpacing: -0.8,
                        color: primaryText,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '/ 80',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: labelText,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  height: 3,
                  decoration: BoxDecoration(
                    color: _hairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: (data.weekScore / 80).clamp(0.0, 1.0),
                    child: Container(
                      decoration: BoxDecoration(
                        color: atGoal ? _good : brandSaffron,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _coachNote(int delta) {
    final String note;
    if (delta > 5) {
      note = t("You're braking smoother this week. Keep it up.");
    } else if (delta > 0) {
      note = t("Small gains add up. You're trending up.");
    } else if (delta == 0) {
      note = t("Steady week — try one mindful trip a day.");
    } else if (delta > -5) {
      note = t("Slight dip. A calmer drive home tomorrow could fix it.");
    } else {
      note = t("Heavier braking this week. Ease into stops.");
    }
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Container(
        decoration: const Border(
          left: BorderSide(color: _hairline, width: 1),
        ).toPaint(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 0, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'DriveIn',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.4,
                  color: labelText,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                note,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w300,
                  letterSpacing: -0.3,
                  height: 1.4,
                  color: primaryText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _deltasList() {
    final rows = [
      _DeltaRow(label: t('Harsh Braking'), now: data.harshBraking, prev: data.prevHarshBraking),
      _DeltaRow(label: t('Harsh Acceleration'), now: data.harshAccel, prev: data.prevHarshAccel),
      _DeltaRow(label: t('Sharp Turns'), now: data.sharpTurns, prev: data.prevSharpTurns),
    ];
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++)
          Container(
            decoration: BoxDecoration(
              border: Border(
                top: i == 0 ? BorderSide(color: _hairline) : BorderSide.none,
                bottom: BorderSide(color: _hairline),
              ),
            ),
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: rows[i],
          ),
      ],
    );
  }
}

class _DeltaRow extends StatelessWidget {
  final String label;
  final int now;
  final int prev;
  const _DeltaRow({required this.label, required this.now, required this.prev});

  @override
  Widget build(BuildContext context) {
    final delta = now - prev;
    final flat = delta == 0;
    final down = delta < 0;
    final color = flat ? labelText : (down ? _good : _bad);
    final marker = flat ? '—' : (down ? '↓ ${delta.abs()}' : '↑ $delta');
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              color: primaryText,
            ),
          ),
        ),
        Text(
          '$now',
          style: GoogleFonts.inter(
            fontSize: 20,
            fontWeight: FontWeight.w300,
            letterSpacing: -0.8,
            color: primaryText,
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 36,
          child: Text(
            marker,
            textAlign: TextAlign.right,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _TrendChartPainter extends CustomPainter {
  final List<int?> current;
  final List<int?> previous;
  _TrendChartPainter({required this.current, required this.previous});

  @override
  void paint(Canvas canvas, Size size) {
    const minScore = 50.0;
    const maxScore = 100.0;
    const padX = 6.0;
    const padY = 14.0;
    final usableW = size.width - padX * 2;
    final usableH = size.height - padY * 2;

    Offset point(int i, int v, int n) {
      final x = padX + (n == 1 ? usableW / 2 : (i / (n - 1)) * usableW);
      final clamped = v.clamp(minScore.round(), maxScore.round()).toDouble();
      final y = size.height - padY -
          ((clamped - minScore) / (maxScore - minScore)) * usableH;
      return Offset(x, y);
    }

    // Dashed gridlines at 70 and 90.
    final grid = Paint()
      ..color = const Color(0xFF242426)
      ..strokeWidth = 0.5;
    for (final v in [70, 90]) {
      final y = size.height - padY -
          ((v - minScore) / (maxScore - minScore)) * usableH;
      _drawDashed(canvas, Offset(padX, y), Offset(size.width - padX, y), grid);
    }

    Path pathOf(List<int?> arr) {
      final p = Path();
      var started = false;
      for (var i = 0; i < arr.length; i++) {
        final v = arr[i];
        if (v == null) continue;
        final pt = point(i, v, arr.length);
        if (!started) {
          p.moveTo(pt.dx, pt.dy);
          started = true;
        } else {
          p.lineTo(pt.dx, pt.dy);
        }
      }
      return p;
    }

    // Previous week — dashed grey background line.
    final prevPath = pathOf(previous);
    final prevPaint = Paint()
      ..color = const Color(0xFF48484A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawPath(_dashPath(prevPath, dash: 2.5, gap: 3), prevPaint);

    // Current week — solid saffron line.
    final curPath = pathOf(current);
    canvas.drawPath(
      curPath,
      Paint()
        ..color = brandSaffron
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Dots on each present current-week point; today's gets a halo.
    Offset? lastPoint;
    var lastIdx = -1;
    for (var i = 0; i < current.length; i++) {
      final v = current[i];
      if (v == null) continue;
      final pt = point(i, v, current.length);
      lastPoint = pt;
      lastIdx = i;
      canvas.drawCircle(pt, 2.2, Paint()..color = primaryText);
    }
    if (lastPoint != null && lastIdx == current.length - 1) {
      canvas.drawCircle(
        lastPoint,
        7,
        Paint()..color = brandSaffron.withValues(alpha: 0.18),
      );
      canvas.drawCircle(lastPoint, 3.5, Paint()..color = brandSaffron);
    }
  }

  void _drawDashed(Canvas canvas, Offset from, Offset to, Paint paint) {
    const dash = 2.0;
    const gap = 3.0;
    final dx = to.dx - from.dx;
    final dy = to.dy - from.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    final ux = dx / dist;
    final uy = dy / dist;
    var t = 0.0;
    while (t < dist) {
      final start = Offset(from.dx + ux * t, from.dy + uy * t);
      final end = Offset(
        from.dx + ux * (t + dash).clamp(0, dist),
        from.dy + uy * (t + dash).clamp(0, dist),
      );
      canvas.drawLine(start, end, paint);
      t += dash + gap;
    }
  }

  // Convert a continuous Path into a dashed Path by walking metrics.
  Path _dashPath(Path src, {required double dash, required double gap}) {
    final out = Path();
    for (final m in src.computeMetrics()) {
      var dist = 0.0;
      while (dist < m.length) {
        final next = math.min(dist + dash, m.length);
        out.addPath(m.extractPath(dist, next), Offset.zero);
        dist = next + gap;
      }
    }
    return out;
  }

  @override
  bool shouldRepaint(covariant _TrendChartPainter old) =>
      old.current != current || old.previous != previous;
}

// Tiny helper so the coach-note left rule renders as a Border decoration.
extension on Border {
  Decoration toPaint() => BoxDecoration(border: this);
}
