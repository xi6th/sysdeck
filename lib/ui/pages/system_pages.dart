import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../widgets/blocs_builder.dart';

import '../../models/host_metrics.dart';
import '../../state/host_cubit.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/host_widgets.dart';
import '../widgets/message_panel.dart';
import '../widgets/panel.dart';
import '../widgets/live_charts.dart';
import '../widgets/time_series_chart.dart';
import '../widgets/usage_color.dart';

String _pct(double v) => '${v.toStringAsFixed(v >= 10 ? 0 : 1)}%';

/// Everything at a glance: CPU, memory, swap, load, heat, network, disk
/// and power, each coloured by how worried to be.
class SystemOverviewPage extends StatelessWidget {
  const SystemOverviewPage({super.key, required this.controller});
  final HostCubit controller;

  @override
  Widget build(BuildContext context) {
    return HostPage(
      controller: controller,
      title: 'System overview',
      builder: (context, s, phone) {
        final cpuLv = usageLevel(s.cpuPercent / 100);
        final loadFrac = s.cores == 0 ? 0.0 : s.load1 / s.cores;
        final hot = s.hottest;
        final bat = s.batteries.isEmpty ? null : s.batteries.first;
        return [
          Text(
            '${s.info.hostname} · ${s.info.os} · kernel ${s.info.kernel}'
            '${s.info.cpuModel.isEmpty ? '' : '\n${s.info.cpuModel} · ${s.cores} cores'}'
            ' · up ${formatDuration(s.uptime)}',
            style: context.text.bodyMedium?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
          TileGrid(
            tiles: [
              StatTile(
                label: 'CPU',
                value: _pct(s.cpuPercent),
                level: cpuLv,
                fraction: s.cpuPercent / 100,
                trend: controller.cpuHistory,
                trendMax: 100,
                sub: '${s.cores} cores · ${s.processCount} processes',
              ),
              StatTile(
                label: 'Memory',
                value: formatBytes(s.memUsed),
                level: usageLevel(s.memFraction),
                fraction: s.memFraction,
                trend: controller.memHistory,
                trendMax: 100,
                sub:
                    '${_pct(s.memFraction * 100)} of ${formatBytes(s.memTotal)}'
                    ' · ${formatBytes(s.memCached)} cached',
              ),
              s.swapTotal == 0
                  ? const StatTile(
                      label: 'Swap',
                      value: 'None',
                      sub: 'No swap configured',
                    )
                  : StatTile(
                      label: 'Swap',
                      value: formatBytes(s.swapUsed),
                      level: usageLevel(s.swapFraction),
                      fraction: s.swapFraction,
                      sub: 'of ${formatBytes(s.swapTotal)}',
                    ),
              StatTile(
                label: 'Load average',
                value: s.load1.toStringAsFixed(2),
                level: usageLevel(loadFrac),
                fraction: loadFrac,
                sub:
                    '5 min ${s.load5.toStringAsFixed(2)} · '
                    '15 min ${s.load15.toStringAsFixed(2)}',
              ),
              if (hot != null)
                StatTile(
                  label: 'Temperature',
                  value: '${hot.celsius.toStringAsFixed(0)} °C',
                  level: tempLevel(
                    hot.celsius,
                    high: hot.high,
                    critical: hot.critical,
                  ),
                  sub: 'Hottest: ${hot.label} (${hot.chip})',
                )
              else
                const StatTile(
                  label: 'Temperature',
                  value: 'No sensors',
                  sub: 'This machine reports none',
                ),
              StatTile(
                label: 'Network',
                value: '↓ ${formatRate(s.rxRate)}',
                trend: controller.rxHistory,
                sub: '↑ ${formatRate(s.txRate)}',
              ),
              StatTile(
                label: 'Disk I/O',
                value: 'R ${formatRate(s.diskRead)}',
                trend: controller.diskReadHistory,
                sub: 'W ${formatRate(s.diskWrite)}',
              ),
              if (bat != null)
                StatTile(
                  label: 'Battery',
                  value: '${bat.percent}%',
                  level: batteryLevel(
                    bat.percent,
                    charging: bat.status != 'Discharging',
                  ),
                  fraction: bat.percent / 100,
                  sub: bat.status,
                )
              else
                StatTile(
                  label: 'Uptime',
                  value: formatDuration(s.uptime),
                  sub: 'Running on mains power',
                ),
            ],
          ),
          _CoresSection(controller: controller, snapshot: s),
          _MemorySection(snapshot: s),
          if (s.disks.isNotEmpty)
            Section(
              title: 'Storage',
              child: Column(
                children: [
                  for (var i = 0; i < s.disks.take(6).length; i++) ...[
                    if (i > 0) const SizedBox(height: 14),
                    MeterRow(
                      label: s.disks[i].mount,
                      value: _pct(s.disks[i].fraction * 100),
                      fraction: s.disks[i].fraction,
                      sub:
                          '${formatBytes(s.disks[i].used)} of '
                          '${formatBytes(s.disks[i].total)} · '
                          '${s.disks[i].device}',
                    ),
                  ],
                ],
              ),
            ),
          const Panel(child: ColorLegend()),
        ];
      },
    );
  }
}

/// Interfaces with live throughput, and what is listening for connections.
class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key, required this.controller});
  final HostCubit controller;

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  bool _hideVirtual = true;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return HostPage(
      controller: c,
      title: 'Network',
      slow: c.refreshPorts,
      builder: (context, s, phone) {
        final nets =
            [
              for (final n in s.nets)
                if (!(_hideVirtual && n.virtual)) n,
            ]..sort((a, b) {
              if (a.loopback != b.loopback) return a.loopback ? 1 : -1;
              return (b.rxRate + b.txRate).compareTo(a.rxRate + a.txRate);
            });
        return [
          TileGrid(
            tiles: [
              StatTile(
                label: 'Download',
                value: formatRate(s.rxRate),
                trend: c.rxHistory,
              ),
              StatTile(
                label: 'Upload',
                value: formatRate(s.txRate),
                trend: c.txHistory,
              ),
              StatTile(
                label: 'Interfaces up',
                value: '${s.nets.where((n) => n.up && !n.loopback).length}',
                sub: 'of ${s.nets.length}',
              ),
              StatTile(
                label: 'Listening ports',
                value: c.portsLoaded ? '${c.ports.length}' : '…',
                sub: c.portsLoaded
                    ? '${c.ports.where((p) => p.exposed).length} reachable from other machines'
                    : null,
              ),
            ],
          ),
          Section(
            title: 'Interfaces',
            trailing: FilterChip(
              label: const Text('Hide Docker & virtual'),
              selected: _hideVirtual,
              onSelected: (v) => setState(() => _hideVirtual = v),
            ),
            child: Column(
              children: [
                for (final n in nets)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      n.virtual ? Icons.hub_outlined : Icons.lan_outlined,
                      color: n.up ? context.status.ok : context.status.idle,
                    ),
                    title: Text(
                      n.name,
                      style: const TextStyle(
                        fontFamily: monoFont,
                        fontFamilyFallback: monoFamilies,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      '${n.up ? 'Up' : 'Down'} · ↓ ${formatBytes(n.rxBytes)} '
                      '· ↑ ${formatBytes(n.txBytes)} total'
                      '${n.rxErrors + n.txErrors > 0 ? ' · ${n.rxErrors + n.txErrors} errors' : ''}',
                      style: TextStyle(
                        color: n.rxErrors + n.txErrors > 0
                            ? context.status.bad
                            : null,
                      ),
                    ),
                    trailing: Text(
                      '↓ ${formatRate(n.rxRate)}\n↑ ${formatRate(n.txRate)}',
                      textAlign: TextAlign.right,
                      style: context.text.bodySmall?.copyWith(
                        fontFeatures: tabular,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Section(
            title: 'Listening ports',
            child: _Ports(controller: c),
          ),
        ];
      },
    );
  }
}

class _Ports extends StatelessWidget {
  const _Ports({required this.controller});
  final HostCubit controller;

  @override
  Widget build(BuildContext context) {
    return BlocsBuilder(
      blocs: [controller],
      builder: (context) {
        final c = controller;
        if (c.portsError != null && c.ports.isEmpty) {
          return Text(c.portsError!.message);
        }
        if (!c.portsLoaded) return const LinearProgressIndicator();
        if (c.ports.isEmpty) return const Text('Nothing is listening.');
        return Column(
          children: [
            for (final p in c.ports)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  p.exposed ? Icons.public : Icons.lock_outline,
                  color: p.exposed ? context.status.warn : context.status.ok,
                ),
                title: Text(
                  '${p.proto.toUpperCase()} ${p.address}:${p.port}',
                  style: const TextStyle(
                    fontFamily: monoFont,
                    fontFamilyFallback: monoFamilies,
                  ),
                ),
                subtitle: Text(
                  p.process == null
                      ? 'Owner not visible to you'
                      : '${p.process}${p.pid == null ? '' : ' (PID ${p.pid})'}',
                ),
                trailing: PillBadge(
                  p.exposed ? 'Reachable' : 'Local only',
                  color: p.exposed ? context.status.warn : context.status.ok,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Temperatures, fans and battery, each drawn the way its data reads best:
/// temperatures as live lines against their limits, fans as live speed,
/// the battery as a filling area.
class SensorsPage extends StatelessWidget {
  const SensorsPage({super.key, required this.controller});
  final HostCubit controller;

  @override
  Widget build(BuildContext context) {
    return HostPage(
      controller: controller,
      title: 'Sensors',
      builder: (context, s, phone) {
        if (s.temps.isEmpty && s.fans.isEmpty && s.batteries.isEmpty) {
          return const [
            SizedBox(
              height: 320,
              child: MessagePanel(
                icon: Icons.thermostat_outlined,
                title: 'No sensors reported',
                body:
                    'Virtual machines and some laptops expose no '
                    'temperature, fan or battery data to Linux.',
              ),
            ),
          ];
        }
        return [
          const Panel(child: ColorLegend()),
          if (s.temps.isNotEmpty)
            _Temperatures(controller: controller, temps: s.temps),
          if (s.fans.isNotEmpty && s.batteries.isNotEmpty && !phone)
            LayoutBuilder(
              builder: (context, box) {
                final fans = _Fans(controller: controller, fans: s.fans);
                final bat = _Batteries(batteries: s.batteries);
                if (box.maxWidth < 820) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [fans, const SizedBox(height: 16), bat],
                  );
                }
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 3, child: fans),
                      const SizedBox(width: 16),
                      Expanded(flex: 2, child: bat),
                    ],
                  ),
                );
              },
            )
          else ...[
            if (s.fans.isNotEmpty) _Fans(controller: controller, fans: s.fans),
            if (s.batteries.isNotEmpty) _Batteries(batteries: s.batteries),
          ],
          if (s.temps.isNotEmpty) _SensorList(temps: s.temps),
        ];
      },
    );
  }
}

String _c(double v) => '${v.round()} °C';

/// Temperatures as live lines, one colour per chip so the picture stays
/// readable; the individual sensors are listed in [_SensorList].
class _Temperatures extends StatelessWidget {
  const _Temperatures({required this.controller, required this.temps});
  final HostCubit controller;
  final List<TempSensor> temps;

  @override
  Widget build(BuildContext context) {
    final chips = <String>[];
    for (final t in temps) {
      if (!chips.contains(t.chip)) chips.add(t.chip);
    }
    final hottest = temps.reduce((a, b) => a.celsius >= b.celsius ? a : b);
    TempSensor hottestOf(String chip) => temps
        .where((t) => t.chip == chip)
        .reduce((a, b) => a.celsius >= b.celsius ? a : b);
    return Section(
      title: 'Temperatures',
      trailing: Text(
        'Hottest ${_c(hottest.celsius)}',
        style: context.text.bodySmall?.copyWith(
          color: tempLevel(
            hottest.celsius,
            high: hottest.high,
            critical: hottest.critical,
          ).color(context),
          fontWeight: FontWeight.w600,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DialGrid(
            count: chips.length,
            maxPerRow: 6,
            builder: (i) =>
                _TempDial(chip: chips[i], sensor: hottestOf(chips[i])),
          ),
        ],
      ),
    );
  }
}

/// The hottest reading of one chip as a dial, with the hot and critical
/// stretches marked. The swatch ties it to the chip's line in the chart.
class _TempDial extends StatelessWidget {
  const _TempDial({required this.chip, required this.sensor});
  final String chip;
  final TempSensor sensor;

  @override
  Widget build(BuildContext context) {
    final t = sensor;
    final crit = t.critical ?? 100;
    final hot = t.high ?? crit - 10;
    final level = tempLevel(t.celsius, high: t.high, critical: t.critical);
    return Semantics(
      container: true,
      label: '$chip ${t.label} ${_c(t.celsius)}, ${level.word}',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
          decoration: BoxDecoration(
            border: Border.all(color: context.status.hairline),
            borderRadius: BorderRadius.circular(controlRadius),
          ),
          child: Column(
            children: [
              ArcGauge(
                value: t.celsius,
                min: 20,
                max: crit + 10,
                size: _dialSize,
                color: level.color(context),
                display: _c(t.celsius),
                zones: [
                  GaugeZone(20, context.status.ok),
                  GaugeZone(hot, context.status.warn),
                  GaugeZone(crit, context.status.bad),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                chip,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelMedium,
              ),
              Text(
                t.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelSmall?.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One section per chip, each drawn the way its readings read best: a chip
/// with many sensors (CPU cores) as bars against the hot and critical
/// lines, a chip with one or two as a big reading on a zone band.
class _SensorList extends StatelessWidget {
  const _SensorList({required this.temps});
  final List<TempSensor> temps;

  @override
  Widget build(BuildContext context) {
    final chips = <String, List<TempSensor>>{};
    for (final t in temps) {
      chips.putIfAbsent(t.chip, () => []).add(t);
    }
    final many = [
      for (final e in chips.entries)
        if (e.value.length >= 3) e,
    ];
    final few = [
      for (final e in chips.entries)
        if (e.value.length < 3) e,
    ];
    final screen = MediaQuery.sizeOf(context).width;
    final perRow = screen < 700 ? 1 : (screen < 1500 ? 2 : 3);
    final rows = (few.length / perRow).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in many) ...[
          _ChipBars(chip: e.key, sensors: e.value),
          const SizedBox(height: 16),
        ],
        for (var r = 0; r < rows; r++) ...[
          if (r > 0) const SizedBox(height: 16),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var c = 0; c < perRow; c++) ...[
                  if (c > 0) const SizedBox(width: 16),
                  Expanded(
                    child: r * perRow + c < few.length
                        ? _ChipReadout(
                            chip: few[r * perRow + c].key,
                            sensors: few[r * perRow + c].value,
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

String _hottestNote(List<TempSensor> list) {
  final h = list.reduce((a, b) => a.celsius >= b.celsius ? a : b);
  return 'Hottest ${h.label} · ${_c(h.celsius)}';
}

/// Many readings from one chip: a bar each, with the hot and critical
/// marks drawn across so the odd one out is obvious.
class _ChipBars extends StatelessWidget {
  const _ChipBars({required this.chip, required this.sensors});
  final String chip;
  final List<TempSensor> sensors;

  static const _plotH = 170.0;

  @override
  Widget build(BuildContext context) {
    final list = [...sensors]
      ..sort((a, b) {
        // Package first, then cores in order.
        final pa = a.label.toLowerCase().startsWith('package') ? 0 : 1;
        final pb = b.label.toLowerCase().startsWith('package') ? 0 : 1;
        return pa != pb ? pa - pb : a.label.compareTo(b.label);
      });
    final crit = list.map((t) => t.critical ?? 100).reduce(math.max);
    final hot = list
        .map((t) => t.high ?? (t.critical ?? 100) - 10)
        .reduce(math.min);
    const lo = 20.0;
    final hi = crit + 10;
    final st = context.status;
    final muted = context.scheme.onSurfaceVariant;
    double frac(double v) => ((v - lo) / (hi - lo)).clamp(0.0, 1.0);
    return Section(
      title: chip,
      trailing: Text(
        _hottestNote(list),
        style: context.text.bodySmall?.copyWith(color: muted),
      ),
      child: Semantics(
        container: true,
        label:
            '$chip: ${[for (final t in list) '${t.label} ${_c(t.celsius)}'].join(', ')}',
        child: ExcludeSemantics(
          child: SizedBox(
            height: _plotH + 44,
            child: Stack(
              children: [
                // Zones and the two limit lines, behind the bars.
                Positioned(
                  left: 0,
                  right: 0,
                  top: 18,
                  height: _plotH,
                  child: CustomPaint(
                    painter: _ZonePainter(
                      hotAt: frac(hot),
                      critAt: frac(crit),
                      hotLabel: 'Hot ${_c(hot)}',
                      critLabel: 'Limit ${_c(crit)}',
                      hot: st.warn,
                      bad: st.bad,
                      grid: st.hairline,
                      style: context.text.labelSmall!.copyWith(fontSize: 10.5),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < list.length; i++) ...[
                        if (i > 0) const SizedBox(width: 10),
                        Expanded(
                          child: _TempBar(
                            sensor: list[i],
                            fraction: frac(list[i].celsius),
                            plotHeight: _plotH,
                          ),
                        ),
                      ],
                      // Room for the limit labels at the right edge.
                      const SizedBox(width: 0),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TempBar extends StatelessWidget {
  const _TempBar({
    required this.sensor,
    required this.fraction,
    required this.plotHeight,
  });
  final TempSensor sensor;
  final double fraction;
  final double plotHeight;

  @override
  Widget build(BuildContext context) {
    final t = sensor;
    final col = tempLevel(
      t.celsius,
      high: t.high,
      critical: t.critical,
    ).color(context);
    final label = t.label.replaceFirst(RegExp('^Package id '), 'Pkg ');
    return Tooltip(
      message: '${t.label}: ${_c(t.celsius)}',
      child: Column(
        children: [
          SizedBox(
            height: plotHeight + 18,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: fraction),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (context, f, _) => Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    '${t.celsius.round()}°',
                    style: context.text.labelSmall?.copyWith(
                      color: col,
                      fontWeight: FontWeight.w600,
                      fontFeatures: tabular,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 44),
                      child: FractionallySizedBox(
                        heightFactor:
                            math.max(f, 0.02) *
                            plotHeight /
                            (plotHeight + 18 - 16),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [col, col.withValues(alpha: 0.55)],
                            ),
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(5),
                            ),
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.labelSmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _ZonePainter extends CustomPainter {
  _ZonePainter({
    required this.hotAt,
    required this.critAt,
    required this.hotLabel,
    required this.critLabel,
    required this.hot,
    required this.bad,
    required this.grid,
    required this.style,
  });
  final double hotAt;
  final double critAt;
  final String hotLabel;
  final String critLabel;
  final Color hot;
  final Color bad;
  final Color grid;
  final TextStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    double y(double f) => size.height - size.height * f;
    // Hot and over-the-limit stretches as faint bands.
    canvas.drawRect(
      Rect.fromLTRB(0, y(critAt), size.width, y(hotAt)),
      Paint()..color = hot.withValues(alpha: 0.08),
    );
    canvas.drawRect(
      Rect.fromLTRB(0, 0, size.width, y(critAt)),
      Paint()..color = bad.withValues(alpha: 0.08),
    );
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, size.height),
      Paint()
        ..color = grid
        ..strokeWidth = 1,
    );
    void dashed(double f, Color c, String text) {
      final yy = y(f);
      final p = Paint()
        ..color = c.withValues(alpha: 0.75)
        ..strokeWidth = 1;
      for (var x = 0.0; x < size.width; x += 8) {
        canvas.drawLine(
          Offset(x, yy),
          Offset(math.min(x + 4, size.width), yy),
          p,
        );
      }
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: style.copyWith(color: c),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width - tp.width, yy - tp.height - 1));
    }

    dashed(hotAt, hot, hotLabel);
    dashed(critAt, bad, critLabel);
  }

  @override
  bool shouldRepaint(_ZonePainter old) =>
      old.hotAt != hotAt || old.critAt != critAt || old.grid != grid;
}

/// One or two readings from a chip: the number large, and below it a band
/// split into normal, hot and over-the-limit with a marker where it sits.
class _ChipReadout extends StatelessWidget {
  const _ChipReadout({required this.chip, required this.sensors});
  final String chip;
  final List<TempSensor> sensors;

  @override
  Widget build(BuildContext context) {
    final muted = context.scheme.onSurfaceVariant;
    final st = context.status;
    return Section(
      title: chip,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sensors.length; i++) ...[
            if (i > 0) const SizedBox(height: 18),
            () {
              final t = sensors[i];
              final crit = t.critical ?? 100;
              final hot = t.high ?? crit - 10;
              final level = tempLevel(
                t.celsius,
                high: t.high,
                critical: t.critical,
              );
              final col = level.color(context);
              return Semantics(
                container: true,
                label:
                    '${t.chip} ${t.label} ${_c(t.celsius)}, ${level.word}, '
                    'limit ${_c(crit)}',
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            _c(t.celsius),
                            style: context.text.headlineSmall?.copyWith(
                              color: col,
                              fontWeight: FontWeight.w600,
                              fontFeatures: tabular,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              t.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall?.copyWith(
                                color: muted,
                              ),
                            ),
                          ),
                          Text(
                            'limit ${_c(crit)}',
                            style: context.text.labelSmall?.copyWith(
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 22,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: t.celsius),
                          duration: const Duration(milliseconds: 700),
                          curve: Curves.easeOutCubic,
                          builder: (context, v, _) => CustomPaint(
                            painter: _DotPlotPainter(
                              value: v,
                              min: 20,
                              max: crit + 10,
                              hot: hot,
                              crit: crit,
                              ok: st.ok,
                              warn: st.warn,
                              bad: st.bad,
                              color: col,
                              ring: context.scheme.surface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }(),
          ],
        ],
      ),
    );
  }
}

class _DotPlotPainter extends CustomPainter {
  _DotPlotPainter({
    required this.value,
    required this.min,
    required this.max,
    required this.hot,
    required this.crit,
    required this.ok,
    required this.warn,
    required this.bad,
    required this.color,
    required this.ring,
  });
  final double value;
  final double min;
  final double max;
  final double hot;
  final double crit;
  final Color ok;
  final Color warn;
  final Color bad;
  final Color color;
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    const r = 7.0;
    final left = r;
    final width = size.width - r * 2;
    double xOf(double v) =>
        left + width * ((v - min) / (max - min)).clamp(0.0, 1.0);
    final cy = size.height / 2;
    final h = 6.0;
    void band(double from, double to, Color c) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(xOf(from), cy - h / 2, xOf(to), cy + h / 2),
          const Radius.circular(3),
        ),
        Paint()..color = c.withValues(alpha: 0.28),
      );
    }

    // Slight gaps between the zones.
    band(min, hot - 0.6, ok);
    band(hot + 0.6, crit - 0.6, warn);
    band(crit + 0.6, max, bad);
    final x = xOf(value);
    // The part of the band already passed, in the reading's own colour.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(left, cy - 1.5, x, cy + 1.5),
        const Radius.circular(1.5),
      ),
      Paint()..color = color.withValues(alpha: 0.9),
    );
    canvas.drawCircle(Offset(x, cy), r, Paint()..color = ring);
    canvas.drawCircle(Offset(x, cy), r - 2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DotPlotPainter old) =>
      old.value != value || old.color != color || old.ring != ring;
}

class _Fans extends StatelessWidget {
  const _Fans({required this.controller, required this.fans});
  final HostCubit controller;
  final List<FanSensor> fans;

  @override
  Widget build(BuildContext context) {
    return Section(
      title: 'Fans',
      trailing: Text(
        'Speed, live',
        style: context.text.bodySmall?.copyWith(
          color: context.scheme.onSurfaceVariant,
        ),
      ),
      child: _DialGrid(
        count: fans.length,
        builder: (i) {
          final f = fans[i];
          final peak = controller
              .series('fan:${f.chip}/${f.label}')
              .fold<double>(f.rpm.toDouble(), math.max);
          // A fan's own top speed is not reported; the dial scales to the
          // fastest it has been seen, with room above.
          final top = math
              .max(2000, ((peak * 1.3) / 500).ceil() * 500)
              .toDouble();
          return Semantics(
            container: true,
            label: '${f.label} ${f.rpm} rpm',
            child: ExcludeSemantics(
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
                decoration: BoxDecoration(
                  border: Border.all(color: context.status.hairline),
                  borderRadius: BorderRadius.circular(controlRadius),
                ),
                child: Column(
                  children: [
                    ArcGauge(
                      value: f.rpm.toDouble(),
                      min: 0,
                      max: top,
                      size: _dialSize,
                      display: '${f.rpm}',
                      caption: 'rpm',
                      zones: [GaugeZone(0, context.accentText)],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      f.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelMedium,
                    ),
                    Text(
                      f.chip,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall?.copyWith(
                        color: context.scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Dials in equal cells that share the full width of their section. It
/// uses no LayoutBuilder, so it can sit in a row that is sized to its
/// tallest member.
class _DialGrid extends StatelessWidget {
  const _DialGrid({
    required this.count,
    required this.builder,
    this.maxPerRow = 4,
  });
  final int count;
  final Widget Function(int index) builder;
  final int maxPerRow;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).width;
    final cap = screen < 600
        ? 2
        : (screen < 1000 ? math.min(3, maxPerRow) : maxPerRow);
    final perRow = math.max(1, math.min(count, cap));
    final rows = (count / perRow).ceil();
    return Column(
      children: [
        for (var r = 0; r < rows; r++) ...[
          if (r > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var c = 0; c < perRow; c++) ...[
                  if (c > 0) const SizedBox(width: 12),
                  Expanded(
                    child: r * perRow + c < count
                        ? builder(r * perRow + c)
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

const _dialSize = 136.0;

class _Batteries extends StatelessWidget {
  const _Batteries({required this.batteries});
  final List<BatteryInfo> batteries;

  @override
  Widget build(BuildContext context) {
    return Section(
      title: 'Battery',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < batteries.length; i++) ...[
            if (i > 0) const Divider(height: 28),
            _Battery(info: batteries[i]),
          ],
        ],
      ),
    );
  }
}

class _Battery extends StatelessWidget {
  const _Battery({required this.info});
  final BatteryInfo info;

  @override
  Widget build(BuildContext context) {
    final level = batteryLevel(
      info.percent,
      charging: info.status != 'Discharging',
    );
    final col = level.color(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${info.percent}%',
              style: context.text.headlineSmall?.copyWith(
                color: col,
                fontWeight: FontWeight.w600,
                fontFeatures: tabular,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${info.name} · ${info.status}'
                  '${info.onAc == true ? ' · on mains power' : ''}',
                  style: context.text.bodySmall?.copyWith(
                    color: context.scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: CellBattery(percent: info.percent, color: col),
        ),
      ],
    );
  }
}

/// Where the memory is: used by programs, kept as cache (and given back
/// when needed), and free. One bar, since it is parts of a whole.
class _MemorySection extends StatelessWidget {
  const _MemorySection({required this.snapshot});
  final HostSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final s = snapshot;
    final cached = math.min(s.memCached, math.max(0, s.memTotal - s.memUsed));
    final free = math.max(0, s.memTotal - s.memUsed - cached);
    final st = context.status;
    return Section(
      title: 'Memory',
      trailing: Text(
        formatBytes(s.memTotal),
        style: context.text.bodySmall?.copyWith(
          color: context.scheme.onSurfaceVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PartsBar(
            parts: [
              (
                'In use',
                s.memUsed.toDouble(),
                usageLevel(s.memFraction).color(context),
                formatBytes(s.memUsed),
              ),
              ('Cache', cached.toDouble(), st.idle, formatBytes(cached)),
              (
                'Free',
                free.toDouble(),
                context.status.hairline,
                formatBytes(free),
              ),
            ],
          ),
          if (s.swapTotal > 0) ...[
            const SizedBox(height: 18),
            PartsBar(
              parts: [
                (
                  'Swap in use',
                  s.swapUsed.toDouble(),
                  usageLevel(s.swapFraction).color(context),
                  formatBytes(s.swapUsed),
                ),
                (
                  'Swap free',
                  (s.swapTotal - s.swapUsed).toDouble(),
                  context.status.hairline,
                  formatBytes(s.swapTotal - s.swapUsed),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Every core's load over the last minutes as one live chart, with the
/// average in bold, and the current load per core as bars underneath.
class _CoresSection extends StatelessWidget {
  const _CoresSection({required this.controller, required this.snapshot});
  final HostCubit controller;
  final HostSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final cores = controller.coreHistory;
    final colors = chartColors(context, cores.length);
    final len = cores.isEmpty ? 0 : cores.map((c) => c.length).reduce(math.min);
    final avg = [
      for (var i = 0; i < len; i++)
        cores.map((c) => c[c.length - len + i]).reduce((a, b) => a + b) /
            cores.length,
    ];
    return Section(
      title: 'CPU cores',
      trailing: Text(
        '${snapshot.cores} logical cores · live',
        style: context.text.bodySmall?.copyWith(
          color: context.scheme.onSurfaceVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TimeSeriesChart(
            height: 240,
            minY: 0,
            maxY: 100,
            stamp: controller.samples,
            ticks: 5,
            format: (v) => '${v.round()} %',
            semanticLabel:
                'CPU load per core, live. Average ${_pct(snapshot.cpuPercent)}.',
            series: [
              for (var i = 0; i < cores.length; i++)
                ChartSeries(
                  label: 'Core $i',
                  values: cores[i],
                  color: colors[i].withValues(alpha: 0.75),
                  width: 1.2,
                ),
              ChartSeries(
                label: 'Average',
                values: avg,
                color: context.scheme.onSurface,
                width: 2.4,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Right now',
            style: context.text.labelMedium?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          LiveBars(
            height: 110,
            values: snapshot.perCore,
            labels: [
              for (var i = 0; i < snapshot.perCore.length; i++) 'CPU${i + 1}',
            ],
            format: (v) => '${v.round()}%',
            colorFor: (_, v) => usageLevel(v / 100).color(context),
          ),
        ],
      ),
    );
  }
}
