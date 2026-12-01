import '../services/appearance_service.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/litter.dart';
import '../models/barn.dart';
import '../models/transaction.dart' as finance;
import '../services/database_service.dart';
import '../services/settings_service.dart';
import '../services/format_utils.dart';
import '../models/rabbit.dart';
import '../models/breed.dart';
import 'rabbit_detail_screen.dart';
import 'kit_detail_screen.dart';
import 'add_rabbit_screen.dart';
import 'pedigree_screen.dart';
import '../widgets/certificate_card.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../widgets/modals/log_birth_modal.dart';
import '../widgets/modals/wean_litter_modal.dart';
import '../widgets/modals/rabbit_picker_modal.dart';
import '../services/app_event_service.dart';
import '../constants/app_colors.dart';
import '../widgets/purple_dialog.dart';
import '../utils/toast_utils.dart';
import 'dart:developer' as developer;

class LittersScreen extends StatefulWidget {
  final String? initialLitterId;
  const LittersScreen({Key? key, this.initialLitterId}) : super(key: key);

  @override
  LittersScreenState createState() => LittersScreenState();
}

class LittersScreenState extends State<LittersScreen> {
  final ScrollController _scrollController = ScrollController();

  void scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0.0);
    }
  }

  Future<void> refresh() async {
    collapseAllLitters();
    await _refreshLitters();
  }

  void collapseAllLitters() {
    if (mounted) {
      setState(() {
        _expandedLitters.clear();
        _expandedStethoscopeLitterId = null;
      });
    } else {
      _expandedLitters.clear();
      _expandedStethoscopeLitterId = null;
    }
  }

  void openDefaultPage() {
    _searchFocusNode.unfocus();
    _searchFocusNode.canRequestFocus = false;
    final defaultStage = SettingsService.instance.defaultNurseryStage;
    if (mounted) {
      setState(() {
        _currentStage = defaultStage;
        _searchQuery = '';
        _locationFilter = null;
        _expandedLitters.clear();
        _expandedStethoscopeLitterId = null;
      });
    }
  }

  final DatabaseService _db = DatabaseService();

  String _currentStage = 'All';
  String _searchQuery = '';
  String? _locationFilter;
  String _grouping = 'none';
  Map<String, String> _filters = {
    'age': 'all',
    'weight': 'all',
  };
  Map<String, bool> _expandedLitters = {};
  String? _expandedStethoscopeLitterId;
  final Map<String, Set<String>> _litterMedChecks = {};
  // litterId -> medKey -> date it was ticked
  final Map<String, Map<String, DateTime>> _litterMedCheckDates = {};
  Map<String, Rabbit> _rabbitMap = {};

  List<Litter> litters = [];
  List<Barn> _barns = [];
  bool _isBarnEditMode = false;
  bool _isLoading = true;
  bool _keyboardWasOpen = false;
  final FocusNode _searchFocusNode = FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    _currentStage = SettingsService.instance.defaultNurseryStage;
    _searchFocusNode.addListener(() {
      if (!_searchFocusNode.hasFocus && _searchFocusNode.canRequestFocus) {
        _searchFocusNode.canRequestFocus = false;
      }
    });
    if (widget.initialLitterId != null) {
      _expandedLitters[widget.initialLitterId!] = true;
    }
    print(' initState called, loading litters...');
    _loadLitters();
    dataChangeNotifier.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    dataChangeNotifier.removeListener(_onDataChanged);
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) _refreshLitters();
  }

  Future<void> _loadLitters() async {
    setState(() => _isLoading = true);

    try {
      final existingLitters = await _db.getLitters();
      final barnsData = await _db.getAllBarns();
      final List<Rabbit> rabbitsData = await _db.getAllRabbits();
      final Map<String, Rabbit> rMap = {for (final Rabbit r in rabbitsData) r.id: r};
      setState(() {
        litters = existingLitters;
        _barns = barnsData.map((b) => Barn.fromMap(b)).toList();
        _rabbitMap = rMap;
        _isLoading = false;
      });
      await _loadLitterMedChecks(existingLitters);
      print(' Loaded ${litters.length} litters from database');
    } catch (e, stackTrace) {
      print('Error loading litters: $e');
      print('Stack trace: $stackTrace');
      setState(() {
        litters = [];
        _isLoading = false;
      });
    }
  }

  Future<void> _loadLitterMedChecks(List<Litter> targetLitters) async {
    final prefs = await SharedPreferences.getInstance();
    final Map<String, Set<String>> loaded = {};
    final Map<String, Map<String, DateTime>> loadedDates = {};
    for (final l in targetLitters) {
      final list = prefs.getStringList('litter_med_checks_${l.id}');
      if (list != null) {
        loaded[l.id] = list.toSet();
      }
      final dates = prefs.getStringList('litter_med_check_dates_${l.id}');
      if (dates != null) {
        final m = <String, DateTime>{};
        for (final e in dates) {
          final i = e.indexOf('|');
          if (i <= 0) continue;
          final d = DateTime.tryParse(e.substring(i + 1));
          if (d != null) m[e.substring(0, i)] = d;
        }
        loadedDates[l.id] = m;
      }
    }
    if (mounted) {
      setState(() {
        _litterMedCheckDates
          ..clear()
          ..addAll(loadedDates);
        _litterMedChecks
          ..clear()
          ..addAll(loaded);
      });
    }
  }

  Future<void> _toggleLitterMedCheck(String litterId, String medKey) async {
    final current = Set<String>.from(_litterMedChecks[litterId] ?? const <String>{});
    final dates = Map<String, DateTime>.from(
        _litterMedCheckDates[litterId] ?? const <String, DateTime>{});
    final bool unticking = current.contains(medKey);
    if (unticking) {
      current.remove(medKey);
      dates.remove(medKey);
    } else {
      current.add(medKey);
      dates[medKey] = DateTime.now();
    }
    setState(() {
      _litterMedChecks[litterId] = current;
      _litterMedCheckDates[litterId] = dates;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('litter_med_checks_$litterId', current.toList());
    await prefs.setStringList(
      'litter_med_check_dates_$litterId',
      dates.entries.map((e) => '${e.key}|${e.value.toIso8601String()}').toList(),
    );

    // Unticking Deworming / Coccidiosis / Mites removes it from EVERY kit in
    // the litter, including one recorded by hand through Record Health.
    if (unticking) {
      final String condition = medKey.split('_').first.toLowerCase();
      if (condition == 'deworming' || condition == 'coccidiosis' || condition == 'mites') {
        final idx = litters.indexWhere((l) => l.id == litterId);
        if (idx != -1) {
          final litter = litters[idx];
          bool changed = false;
          final newKits = litter.kits.map((k) {
            final parts = (k.details ?? '')
                .split('•')
                .map((p) => p.trim())
                .where((p) => p.isNotEmpty)
                .toList();
            final kept = parts.where((p) => !p.toLowerCase().startsWith(condition)).toList();
            if (kept.length == parts.length) return k;
            changed = true;
            return k.copyWith(details: kept.isEmpty ? null : kept.join(' • '));
          }).toList();
          if (changed) {
            await _db.updateLitter(litter.copyWith(kits: newKits));
            await _refreshLitters();
          }
        }
      }
    }
  }

  Future<void> _refreshLitters() async {
    try {
      final loadedLitters = await _db.getLitters();
      final barnsData = await _db.getAllBarns();
      final List<Rabbit> rabbitsData = await _db.getAllRabbits();
      final Map<String, Rabbit> rMap = {for (final Rabbit r in rabbitsData) r.id: r};
      setState(() {
        litters = loadedLitters;
        _barns = barnsData.map((b) => Barn.fromMap(b)).toList();
        _rabbitMap = rMap;
      });
      await _loadLitterMedChecks(loadedLitters);

      // Self-heal: ensure nursing litters have their weanDate aligned with setting
      for (final l in loadedLitters) {
        if (l.status.toLowerCase() == 'nursing') {
          final effective = _getEffectiveWeanDate(l);
          if (l.weanDate == null || l.weanDate!.difference(effective).inDays.abs() >= 1) {
            _db.updateLitter(l.copyWith(weanDate: effective));
          }
        }
      }
      print('Refreshed: ${litters.length} litters');
    } catch (e) {
      print('Error refreshing litters: $e');
    }
  }

  String _getRabbitFullName(String? rabbitId, String fallbackName) {
    if (rabbitId != null && _rabbitMap.containsKey(rabbitId)) {
      final r = _rabbitMap[rabbitId]!;
      if ((r.breederPrefix ?? '').isNotEmpty) {
        return '${r.breederPrefix} ${r.name}'.trim();
      }
      return r.name;
    }
    return fallbackName;
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: appSurface(0xFFFAF9FC),
        appBar: _buildAppBar(),
        body: Center(
          child: CircularProgressIndicator(
            valueColor: AlwaysStoppedAnimation<Color>(kLilacDeep),
          ),
        ),
      );
    }

    final keyboardVisible = MediaQuery.of(context).viewInsets.bottom > 0;
    if (keyboardVisible) {
      _keyboardWasOpen = true;
    } else if (_keyboardWasOpen) {
      _keyboardWasOpen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_searchFocusNode.hasFocus) {
          _searchFocusNode.unfocus();
        }
        _searchFocusNode.canRequestFocus = false;
      });
    }

    return Scaffold(
      backgroundColor: appSurface(0xFFEEDAFE),
      resizeToAvoidBottomInset: false,
      appBar: _buildAppBar(),
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.opaque,
        child: Column(
          children: [
            Container(
              color: appSurface(0xFFE6BEFE),
              child: Column(
                children: [
                  _buildTopMetricCards(),
                  _buildSearchAndGroup(),
                  if (_locationFilter != null) _buildFilterBanner(),
                ],
              ),
            ),
            _buildStageChips(),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragEnd: (DragEndDetails details) {
                  final velocity = details.primaryVelocity ?? 0.0;
                  if (velocity < -150) {
                    _onSwipeGreyBar(true);
                  } else if (velocity > 150) {
                    _onSwipeGreyBar(false);
                  }
                },
                child: _buildLittersList(),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: SizedBox(
        width: 46,
        height: 46,
        child: FloatingActionButton(
          heroTag: 'litter_fab',
          onPressed: () async {
            _searchFocusNode.canRequestFocus = false;
            FocusScope.of(context).unfocus();
            await _showAddLitterDialog();
          },
          backgroundColor: appSurface(0xFFE6BEFE),
          shape: const CircleBorder(),
          elevation: 4,
          child: Icon(
            PhosphorIcons.plus(PhosphorIconsStyle.bold),
            size: 20,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return PreferredSize(
      preferredSize: const Size.fromHeight(50),
      child: Container(
        decoration: BoxDecoration(
          color: appSurface(0xFFE6BEFE),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Align(
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(PhosphorIcons.baby(PhosphorIconsStyle.duotone), color: appColor(0xFF4A3477), size: 24),
                  const SizedBox(width: 8),
                  Text(
                    'Nursery Manager',
                    style: TextStyle(
                      color: appColor(0xFF2C2C2E),
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _isLitterArchived(Litter litter) {
    final lStatus = litter.status.toLowerCase().trim();
    if (lStatus == 'history_only' || lStatus == 'deleted_archive') {
      return false;
    }
    if (lStatus == 'archived' ||
        lStatus == 'died' ||
        lStatus == 'dead' ||
        lStatus == 'cull' ||
        lStatus == 'missed' ||
        lStatus == 'not taken') {
      return true;
    }
    if (litter.missedLitter == true) {
      return true;
    }

    final int born = litter.totalKits ?? 0;
    if (litter.kits.isNotEmpty) {
      final hasActiveKit = litter.kits.any((k) {
        final st = k.status.toLowerCase().trim();
        final details = (k.details ?? '').toLowerCase();
        final bool isTerminal = st == 'dead' ||
            st == 'died' ||
            st == 'deceased' ||
            st == 'sold' ||
            st == 'butchered' ||
            st == 'cull' ||
            st == 'culled';
        final bool isIndependent = st.contains('grow') ||
            st == 'promoted' ||
            st == 'herd' ||
            st == 'added to herd' ||
            details.contains('grow-out') ||
            details.contains('grow out');
        final bool isFosteredOut = st == 'fostered' || details.contains('fostered to');
        return !k.isArchived && !isTerminal && !isIndependent && !isFosteredOut;
      });
      if (!hasActiveKit) return true;
    } else {
      final int alive = litter.aliveKits ?? 0;
      if (born == 0 && alive == 0) return true;
      if (born > 0 && alive == 0) return true;
    }

    return false;
  }

  Widget _buildTopMetricCards() {
    int nursingKits = 0;
    int weanedKitsCount = 0;
    final Set<String> nursingDoes = {};

    // Foster copies live in the foster mom's litter with id 'foster_<sourceLitterId>_<kitId>'.
    // A kit whose copy exists elsewhere is nursing with the foster mom, never with its birth mom.
    final Set<String> fosterCopyIds = {};
    for (final l in litters) {
      for (final k in l.kits) {
        if (k.id.startsWith('foster_')) fosterCopyIds.add(k.id);
      }
    }

    for (final litter in litters) {
      if (_isLitterArchived(litter)) continue;
      final lStatus = litter.status.toLowerCase().trim();
      if (lStatus == 'history_only' || lStatus == 'deleted_archive') continue;

      final doe = _rabbitMap[litter.doeId];
      final String doeStatusStr = doe?.status.name.toLowerCase() ?? '';
      final bool isDoeOpenOrBred = doeStatusStr.contains('open') || doeStatusStr.contains('bred');

      final int weanWeeks = doe?.customWeanWeek ?? SettingsService.instance.weanAge;
      final int weanDays = weanWeeks * 7;
      final bool isWeanAgeReached = (litter.weanDate != null
              ? litter.weanDate!.isBefore(DateTime.now())
              : litter.ageDays >= weanDays) ||
          lStatus == 'weaned';

      final bool isLitterGrowOut = lStatus == 'growout' || lStatus == 'grow out' || lStatus == 'grow-out';
      final bool isLitterQuarantine = lStatus == 'quarantine';

      bool litterHasActiveNursingKit = false;

      if (litter.kits.isNotEmpty) {
        for (final kit in litter.kits) {
          if (kit.isArchived) continue;
          final st = kit.status.toLowerCase().trim();
          if (st == 'dead' || st == 'died' || st == 'deceased' || st == 'sold' || st == 'butchered' || st == 'cull' || st == 'culled') {
            continue;
          }

          // Fostered-out kits are nursing with the foster doe, NOT with this biological doe.
          // They must not be counted under the biological mother's litter.
          final bool isFosteredOut = st == 'fostered' ||
              fosterCopyIds.contains('foster_${litter.id}_${kit.id}') ||
              (kit.details != null && kit.details!.toLowerCase().contains('fostered to'));
          if (isFosteredOut) {
            continue;
          }

          final bool isPromoted = st == 'promoted' || st == 'herd' || st == 'added to herd';
          if (isPromoted) {
            continue;
          }

          // Check if this kit is in Grow-Out
          final bool isKitGrowOut = !isPromoted && (isLitterGrowOut ||
              st == 'growout' ||
              st == 'grow out' ||
              st == 'grow-out' ||
              (kit.details != null &&
                  (kit.details!.toLowerCase().contains('grow-out') || kit.details!.toLowerCase().contains('grow out'))));
          if (isKitGrowOut) {
            // Kits in Grow-out are NOT weaned kits and NOT nursing kits.
            continue;
          }

          // Check if this kit is in Quarantine
          final bool isKitQuarantine = isLitterQuarantine || st == 'quarantine';
          if (isKitQuarantine) {
            continue;
          }

          // Check if this kit is Weaned
          final bool isKitWeaned = st == 'weaned' ||
              (lStatus == 'weaned' && st != 'nursing') ||
              (isWeanAgeReached && st != 'nursing');

          if (isKitWeaned) {
            weanedKitsCount++;
          } else {
            // Kit is actively nursing
            nursingKits++;
            litterHasActiveNursingKit = true;
          }
        }
      } else {
        // Litter without individual kit models
        final count = litter.aliveKits ?? 0;
        if (count > 0 && lStatus != 'fostered') {
          if (isLitterGrowOut || isLitterQuarantine) {
            // Grow-out or quarantine, not counted in weaned or nursing
          } else if (isWeanAgeReached || lStatus == 'weaned') {
            weanedKitsCount += count;
          } else if (!isDoeOpenOrBred) {
            nursingKits += count;
            litterHasActiveNursingKit = true;
          }
        }
      }

      // Nursing mothers count:
      // Must NOT include mothers that have fostered all their kits and are open/bred.
      // Only include actual nursing mothers currently nursing at least one active nursing kit.
      if (litterHasActiveNursingKit && !isDoeOpenOrBred && !isWeanAgeReached && lStatus != 'weaned' && !isLitterGrowOut && !isLitterQuarantine) {
        final doeKey = litter.doeId.isNotEmpty
            ? litter.doeId
            : (litter.doeName.trim().isNotEmpty ? litter.doeName.trim().toLowerCase() : litter.id);
        if (doeKey.isNotEmpty) {
          nursingDoes.add(doeKey);
        }
      }
    }

    final doesInNursingCount = nursingDoes.length;

    return Container(
      width: double.infinity,
      color: appSurface(0xFFE6BEFE),
      padding: const EdgeInsets.only(
        top: 0,
        bottom: 8,
        left: 20,
        right: 20,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
            childAspectRatio: 1.42,
            children: [
              _buildMetricCard(
                count: '$doesInNursingCount',
                label: 'Nursing Does',
              ),
              _buildMetricCard(
                count: '$nursingKits',
                label: 'Nursing Kits',
              ),
              _buildMetricCard(
                count: '$weanedKitsCount',
                label: 'Weaned Kits',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMetricCard({required String count, required String label}) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [appSurface(0xFF86DAFF), appSurface(0xFFF0F9FF)],
        ),
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0284C7).withOpacity(0.08),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                count,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: appColor(0xFF4F4F56),
                  height: 1.1,
                ),
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: appColor(0xFF6E6E73),
                  height: 1.1,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchAndGroup() {
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 40,
              decoration: BoxDecoration(
                color: kAppCardWhite,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: kNeutral300),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(PhosphorIcons.magnifyingGlass(PhosphorIconsStyle.regular), color: kNeutral400, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      focusNode: _searchFocusNode,
                      onTap: () {
                        _searchFocusNode.canRequestFocus = true;
                        _searchFocusNode.requestFocus();
                      },
                      onChanged: (value) => setState(() => _searchQuery = value),
                      onSubmitted: (_) {
                        _searchFocusNode.unfocus();
                        _searchFocusNode.canRequestFocus = false;
                      },
                      onTapOutside: (event) {
                        _searchFocusNode.unfocus();
                        _searchFocusNode.canRequestFocus = false;
                      },
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Search by name or ID',
                        hintStyle: TextStyle(color: kNeutral400, fontSize: 13),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _buildSquareIconButton(
            icon: PhosphorIcons.squaresFour(PhosphorIconsStyle.bold),
            isActive: _grouping != 'none',
            onTap: () async {
              _searchFocusNode.canRequestFocus = false;
              FocusScope.of(context).unfocus();
              await _showGroupingModal();
            },
          ),
          const SizedBox(width: 6),
          _buildSquareIconButton(
            icon: PhosphorIcons.arrowDown(PhosphorIconsStyle.bold),
            isActive: false,
            onTap: () async {
              _searchFocusNode.canRequestFocus = false;
              FocusScope.of(context).unfocus();
              await _showBarnDrawer();
            },
          ),
          const SizedBox(width: 6),
          _buildSquareIconButton(
            icon: PhosphorIcons.funnel(PhosphorIconsStyle.bold),
            isActive: _filters['age'] != 'all' || _filters['weight'] != 'all',
            onTap: _showFilterModal,
          ),
        ],
      ),
    );
  }

  Widget _buildSquareIconButton({required IconData icon, required bool isActive, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: isActive ? kLilacWash : kAppCardWhite,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: isActive ? kLilacLight : kNeutral300),
        ),
        child: Icon(icon, size: 18, color: isActive ? kLilacDeep : kNeutral500),
      ),
    );
  }

  Widget _buildActionButton({required IconData icon, required String label, required VoidCallback onTap, bool isActive = false}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: isActive ? kLilacWash : kAppCardWhite,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: isActive ? kLilacLight : kNeutral300),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: isActive ? kLilacDeep : kNeutral600),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                  color: isActive ? kLilacText : kNeutral700,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showGroupingModal() async {
    _searchFocusNode.canRequestFocus = false;
    FocusScope.of(context).unfocus();
    await showModalBottomSheet(
      context: context,
      backgroundColor: kAppCardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Group By',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kNeutral900, letterSpacing: -0.5),
            ),
            const SizedBox(height: 20),
            _buildGroupingOption('none', 'None', PhosphorIcons.rows(PhosphorIconsStyle.bold)),
            _buildGroupingOption('location', 'Location', PhosphorIcons.mapPin(PhosphorIconsStyle.bold)),
            _buildGroupingOption('dam', 'Dam', PhosphorIcons.genderFemale(PhosphorIconsStyle.bold)),
            _buildGroupingOption('breed', 'Breed', PhosphorIcons.rabbit(PhosphorIconsStyle.bold)),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupingOption(String value, String label, IconData icon) {
    bool isSelected = _grouping == value;
    return GestureDetector(
      onTap: () {
        setState(() => _grouping = value);
        Navigator.pop(context);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: isSelected ? kLilacWash : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isSelected ? kLilacLight : Colors.transparent),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: isSelected ? kLilacDeep : kNeutral600),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? kLilacText : kNeutral700,
              ),
            ),
            const Spacer(),
            if (isSelected) Icon(PhosphorIcons.check(PhosphorIconsStyle.bold), color: kLilacDeep, size: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterBanner() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: kBlueWash,
        border: Border.all(color: kBlueLight),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(PhosphorIcons.mapPin(PhosphorIconsStyle.fill), size: 16, color: kBlueDeep),
          const SizedBox(width: 8),
          Text('Filtering by: ', style: TextStyle(color: kBlueText, fontSize: 13, fontWeight: FontWeight.w500)),
          Text(_locationFilter!, style: TextStyle(color: kBlueText, fontSize: 13, fontWeight: FontWeight.w700)),
          const Spacer(),
          GestureDetector(
            onTap: () => setState(() => _locationFilter = null),
            child: Icon(PhosphorIcons.x(PhosphorIconsStyle.bold), size: 16, color: kBlueDeep),
          ),
        ],
      ),
    );
  }

  void _onSwipeGreyBar(bool isLeftSwipe) {
    const stages = [
      'All',
      'Nursing',
      'Weaned',
      'GrowOut',
      'Archive',
      'Quarantine'
    ];
    int currentIndex = stages.indexOf(_currentStage);
    if (currentIndex == -1) currentIndex = 0;

    if (isLeftSwipe) {
      if (currentIndex < stages.length - 1) {
        FocusScope.of(context).unfocus();
        setState(() {
          _currentStage = stages[currentIndex + 1];
          _expandedLitters.clear();
        });
      }
    } else {
      if (currentIndex > 0) {
        FocusScope.of(context).unfocus();
        setState(() {
          _currentStage = stages[currentIndex - 1];
          _expandedLitters.clear();
        });
      }
    }
  }

  Widget _buildStageChips() {
    final stages = [
      'All',
      'Nursing',
      'Weaned',
      'GrowOut',
      'Archive',
      'Quarantine'
    ];
    final displayLabels = {
      'All': 'ALL',
      'Nursing': 'NURSING',
      'Weaned': 'WEANED',
      'GrowOut': 'GROW-OUT',
      'Archive': 'ARCHIVE',
      'Quarantine': 'QUARANTINE',
    };

    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: appSurface(0xFF8F8A90),
        border: Border(bottom: BorderSide(color: appSurface(0xFF7A757C), width: 0.5)),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: stages.length,
        itemBuilder: (context, index) {
          final stage = stages[index];
          final isActive = _currentStage == stage;

          return GestureDetector(
            onTap: () {
              FocusScope.of(context).unfocus();
              setState(() {
                _currentStage = stage;
                _expandedLitters.clear();
              });
            },
            onLongPress: () async {
              await SettingsService.instance.setDefaultNurseryStage(stage);
              setState(() {
                _currentStage = stage;
              });
              if (context.mounted) {
                ToastUtils.showSuccess(
                  context,
                  'Default Nursery page set to ${displayLabels[stage] ?? stage.toUpperCase()}',
                );
              }
            },
            child: Container(
              margin: const EdgeInsets.only(right: 20),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: isActive ? Colors.white : Colors.transparent,
                    width: 2.5,
                  ),
                ),
              ),
              child: Align(
                alignment: Alignment.center,
                child: Text(
                  displayLabels[stage] ?? stage.toUpperCase(),
                  style: TextStyle(
                    color: isActive ? Colors.white : Colors.white.withOpacity(0.65),
                    fontSize: 13,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  List<Litter> _getFilteredLitters() {
    final filteredList = litters.where(
      (
        litter,
      ) {
        final lStatus = litter.status.toLowerCase().trim();
        if (lStatus == 'history_only' || lStatus == 'deleted_archive') {
          return false;
        }
        // Missed Litters and Died Litters go directly to Litter History (not Nursery Archive)
        final int bornCount = litter.totalKits ?? 0;
        final int aliveCount = litter.aliveKits ?? 0;
        final bool isMissedLitter = litter.missedLitter == true ||
            (bornCount == 0 && aliveCount == 0 && litter.kits.isEmpty) ||
            lStatus == 'missed' ||
            lStatus == 'not taken';
        final bool hasFosteredKits = litter.kits.any((k) =>
            k.status.toLowerCase() == 'fostered' ||
            (k.details != null && k.details!.toLowerCase().contains('fostered to')));
        final bool allKitsDead = (litter.kits.isNotEmpty &&
                litter.kits.every((k) {
                  final s = k.status.toLowerCase().trim();
                  return s == 'dead' || s == 'died' || s == 'deceased';
                })) ||
            (litter.kits.isEmpty && bornCount > 0 && (litter.deadKits ?? 0) >= bornCount && aliveCount == 0);
        final bool isDiedLitter = !isMissedLitter &&
            !hasFosteredKits &&
            (lStatus == 'died' || lStatus == 'dead' || allKitsDead);
        if (isMissedLitter || isDiedLitter) {
          return false;
        }
        final cStage = _currentStage.toLowerCase();

        // Search filter
        if (_searchQuery.isNotEmpty) {
          final query = _searchQuery.toLowerCase();
          final searchText = '${litter.id} ${litter.sire} ${litter.dam} ${litter.breed}'.toLowerCase();
          if (!searchText.contains(query)) return false;
        }

        // Location filter
        if (_locationFilter != null && litter.location != _locationFilter) return false;

        final isArchived = _isLitterArchived(litter);

        // Archive stage: Missed litters, Litter died, all-sold/died litters
        if (cStage == 'archive') {
          return isArchived;
        }

        // Active stages: if the entire litter is archived, only show if it has active kits matching this stage
        if (isArchived) {
          final hasActiveMatchingKit = litter.kits.any((kit) => _kitMatchesStage(kit, litter));
          if (!hasActiveMatchingKit) return false;
        }

        // Age filter
        if (_filters['age'] == 'young' && litter.ageDays >= 28) return false;
        if (_filters['age'] == 'mid' && (litter.ageDays < 28 || litter.ageDays > 56)) return false;
        if (_filters['age'] == 'old' && litter.ageDays <= 56) return false;

        if (cStage == 'all') {
          return true;
        }

        final kits = _getOrGenerateLitterKits(litter);
        if (cStage == 'growout' || cStage == 'grow out' || cStage == 'grow-out') {
          return kits.any((kit) => _kitMatchesStage(kit, litter));
        }
        if (cStage == 'quarantine') {
          return kits.any((kit) => _kitMatchesStage(kit, litter));
        }
        if (cStage == 'weaned') {
          return kits.any((kit) => _kitMatchesStage(kit, litter));
        }
        if (cStage == 'nursing') {
          return kits.any((kit) => _kitMatchesStage(kit, litter));
        }
        if (cStage == 'archive') {
          return kits.any((kit) => _kitMatchesStage(kit, litter)) || lStatus == 'archived' || lStatus == 'sold' || lStatus == 'cull' || lStatus == 'died' || lStatus == 'history_only';
        }

        return lStatus == cStage;
      },
    ).toList();

    // Requirement 7: Sort tiles from Oldest Kindle date (top) to latest kindle date (bottom)
    filteredList.sort((a, b) {
      final dateA = a.kindleDate ?? a.dob ?? a.breedDate;
      final dateB = b.kindleDate ?? b.dob ?? b.breedDate;
      return dateA.compareTo(dateB); // Ascending order
    });

    return filteredList;
  }

  Widget _buildLittersList() {
    final filtered = _getFilteredLitters();

    if (filtered.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(PhosphorIcons.archive(PhosphorIconsStyle.duotone), size: 64, color: kNeutral200),
            const SizedBox(height: 16),
            Text(
              'No litters found',
              style: TextStyle(color: kNeutral500, fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.2),
            ),
          ],
        ),
      );
    }

    if (_grouping == 'none') {
      return ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.all(16),
        itemCount: filtered.length,
        itemBuilder: (context, index) => _buildLitterCard(filtered[index]),
      );
    }

    // Grouped view
    Map<String, List<Litter>> groups = {};
    for (var litter in filtered) {
      String key = litter.breed;
      if (_grouping == 'dam') key = litter.dam;
      if (_grouping == 'location') key = litter.location;
      groups.putIfAbsent(key, () => []).add(litter);
    }

    List<String> sortedKeys = groups.keys.toList()..sort();

    return ListView(
      controller: _scrollController,
      padding: const EdgeInsets.all(16),
      children: sortedKeys.map((key) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Icon(
                    _grouping == 'location' ? PhosphorIcons.mapPin(PhosphorIconsStyle.bold) : PhosphorIcons.package(PhosphorIconsStyle.bold),
                    size: 14,
                    color: kNeutral400,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    key.toUpperCase(),
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: kNeutral500, letterSpacing: 0.8),
                  ),
                ],
              ),
            ),
            ...groups[key]!.map((litter) => _buildLitterCard(litter)),
          ],
        );
      }).toList(),
    );
  }

  void _showEditLitterDialog(Litter litter) async {
    final doe = await _db.getRabbit(litter.doeId);
    if (doe != null && mounted) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (context) => LogBirthModal(doe: doe, existingLitter: litter, onComplete: () => _refreshLitters()),
      );
    }
  }

  void _showAddKitDialog(Litter litter) async {
    // Basic kit addition logic
    final updatedKits = List<Kit>.from(litter.kits);
    if (updatedKits.isEmpty && (litter.aliveKits ?? 0) > 0) {
      for (int i = 0; i < (litter.aliveKits ?? 0); i++) {
        updatedKits.add(Kit(
          id: 'K-${i + 1}',
          sex: 'U',
          color: 'Unknown',
          weight: 0.0,
          status: litter.status.toLowerCase() == 'weaned' ? 'Weaned' : 'Nursing',
        ));
      }
    }
    int maxId = 0;
    for (final k in updatedKits) {
      final numStr = k.id.replaceAll(RegExp(r'[^0-9]'), '');
      final parsed = int.tryParse(numStr) ?? 0;
      if (parsed > maxId) maxId = parsed;
    }
    final nextId = maxId + 1;

    updatedKits.add(Kit(
      id: 'K-$nextId',
      sex: 'U',
      color: 'Unknown',
      weight: 0.0,
      status: litter.status.toLowerCase() == 'weaned' ? 'Weaned' : 'Nursing',
    ));

    final updatedLitter = litter.copyWith(
      kits: updatedKits,
      totalKits: (litter.totalKits ?? 0) + 1,
      aliveKits: (litter.aliveKits ?? 0) + 1,
    );
    await _db.updateLitter(updatedLitter);
    await _refreshLitters();
  }



  DateTime _getEffectiveWeanDate(Litter litter) {
    final doe = _rabbitMap[litter.doeId];
    final int weanWeeks = doe?.customWeanWeek ?? SettingsService.instance.weanAge;
    final birth = litter.dob ?? litter.kindleDate;

    // For active nursing litters (or in Nursing stage), expected wean date is always calculated from birth + weanAge weeks
    if (litter.status.toLowerCase() == 'nursing' || _currentStage.toLowerCase() == 'nursing') {
      if (birth != null) {
        return birth.add(Duration(days: weanWeeks * 7));
      }
      return litter.breedDate.add(Duration(days: 31 + weanWeeks * 7));
    }

    if (litter.weanDate != null) {
      return litter.weanDate!;
    }
    if (birth != null) {
      return birth.add(Duration(days: weanWeeks * 7));
    }
    return litter.breedDate.add(Duration(days: 31 + weanWeeks * 7));
  }

  String _formatNurseryDate(DateTime? date) {
    if (date == null) return '-';
    return DateFormat("MMM dd ''yy").format(date);
  }

  String _formatNurseryAge(Litter litter) {
    final dob = litter.dob ?? litter.kindleDate;
    int days = litter.ageDays;
    if (dob != null) {
      final now = DateTime.now();
      if (dob.isAfter(now)) return '0d';
      days = now.difference(dob).inDays;
    }
    if (days <= 0) return '0d';
    if (days >= 84 && dob != null) {
      return FormatUtils.formatAge(dob);
    }
    final int weeks = days ~/ 7;
    final int remDays = days % 7;
    if (weeks == 0) return '${remDays}d';
    if (remDays == 0) return '${weeks}w';
    return '${weeks}w ${remDays}d';
  }

  String _ageString(int days, {DateTime? dob}) {
    if (dob != null) {
      final now = DateTime.now();
      if (dob.isAfter(now)) return '0d';
      days = now.difference(dob).inDays;
    }
    if (days <= 0) return '0d';
    if (days >= 84 && dob != null) {
      return FormatUtils.formatAge(dob);
    }
    final int weeks = days ~/ 7;
    final int remDays = days % 7;
    if (weeks == 0) return '${remDays}d';
    if (remDays == 0) return '${weeks}w';
    return '${weeks}w ${remDays}d';
  }

  Widget _buildParentNameText(Rabbit? rabbit, String fallbackName, bool isDoe, {TextAlign textAlign = TextAlign.center}) {
    final prefix = (rabbit?.breederPrefix ?? '').trim();
    final name = (rabbit?.name ?? fallbackName).trim();
    final nameColor = isDoe ? appColor(0xFFE04F9F) : appColor(0xFF2196F3);

    return Text.rich(
      TextSpan(
        children: [
          if (prefix.isNotEmpty)
            TextSpan(
              text: '$prefix ',
              style: TextStyle(
                color: appColor(0xFF787774),
                fontWeight: FontWeight.w700,
              ),
            ),
          TextSpan(
            text: name,
            style: TextStyle(
              color: nameColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      style: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
    );
  }

  /// "Deworming: Nov 26, 2026" lines for each medication ticked on the litter's
  /// health checklist. Not shown for peanuts; litter-box cleaning is excluded.
  List<String> _kitMedLines(Litter litter, Kit kit) {
    if (_isPeanutKit(litter, kit)) return const [];
    final keys = _litterMedChecks[litter.id];
    if (keys == null || keys.isEmpty) return const [];
    final dates = _litterMedCheckDates[litter.id] ?? const <String, DateTime>{};
    const order = [
      'deworming_4w', 'coccidiosis_4w', 'mites_4w',
      'deworming_8w', 'coccidiosis_8w', 'mites_8w',
    ];
    const names = {'deworming': 'Deworming', 'coccidiosis': 'Coccidiosis', 'mites': 'Mites'};
    final lines = <String>[];
    for (final k in order) {
      if (!keys.contains(k)) continue;
      final name = names[k.split('_').first]!;
      DateTime? d = dates[k];
      if (d == null) {
        // Ticked before dates were recorded: fall back to the scheduled date
        final dob = litter.kindleDate ?? litter.dob;
        d = dob.add(Duration(days: k.endsWith('8w') ? 56 : 28));
      }
      lines.add('$name: ${FormatUtils.formatDate(d)}');
    }
    return lines;
  }

  static const Set<String> _nonHealthPrefixes = {
    'reserved', 'buyer', 'sold to', 'fostered to', 'fostered from', 'peanut',
  };

  /// Health entries stored in a kit's details, e.g. "Deworming: Fenben (Nov 10, 2026)".
  List<String> _kitHealthParts(String? details) {
    if (details == null || details.trim().isEmpty) return const [];
    return details
        .split('•')
        .map((p) => p.trim())
        .where((p) {
          final lower = p.toLowerCase();
          if (lower.startsWith('peanut') || lower.startsWith('deceased') ||
              lower.startsWith('sold') || lower.startsWith('fostered')) {
            return false;
          }
          final i = p.indexOf(':');
          if (i > 0) {
            return !_nonHealthPrefixes.contains(p.substring(0, i).trim().toLowerCase());
          }
          // "Deworming (Nov 26, 2026)" - condition saved without a treatment
          if (RegExp(r'\(.*\d{4}\)$').hasMatch(p)) return true;
          const conditions = [
            'deworming', 'nest box eye', 'vaccination', 'grooming', 'bloat', 'diarrhea',
            'nasal discharge', 'gi statis', 'teeth grinding', 'mites', 'coccidiosis',
          ];
          return conditions.contains(lower);
        })
        .toList();
  }

  String _removeDetailPart(String? details, String part) {
    final parts = (details ?? '')
        .split('•')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    parts.removeWhere((p) => p == part); // also clears accidental duplicates
    return parts.join(' • ');
  }

  /// Applies [change] to one kit of [litter] and saves the litter.
  Future<void> _updateKit(Litter litter, Kit kit, Kit Function(Kit k) change,
      {int? peanutsProduced}) async {
    final litterIndex = litters.indexWhere((l) => l.id == litter.id);
    if (litterIndex == -1) return;
    final currentLitter = litters[litterIndex];
    final kitsList = _getOrGenerateLitterKits(currentLitter);
    final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
    bool updated = false;
    final updatedKits = kitsList.map((k) {
      final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
      final bool isExactId = k.id == kit.id;
      final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
          (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
          kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
      if ((isExactId || isNumericMatch) && !updated) {
        updated = true;
        return change(k);
      }
      return k;
    }).toList();
    await _db.updateLitter(currentLitter.copyWith(
      kits: updatedKits,
      peanutsProduced: peanutsProduced ?? currentLitter.peanutsProduced,
    ));
    await _refreshLitters();
  }

  /// "Not Peanut": turn a peanut back into a regular live kit.
  Future<void> _markKitNotPeanut(Litter litter, Kit kit) async {
    final current = (litter.peanutsProduced ?? 0);
    await _updateKit(
      litter,
      kit,
      (k) {
        final remaining = (k.details ?? '')
            .split('•')
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty && !p.toLowerCase().contains('peanut'))
            .join(' • ');
        return k.copyWith(
          color: k.color.trim().toLowerCase() == 'peanut' ? 'Unknown' : k.color,
          details: remaining.isEmpty ? null : remaining,
        );
      },
      peanutsProduced: current > 0 ? current - 1 : 0,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Kit ${_getKitDisplayTag(litter, kit)} is no longer a peanut'),
          backgroundColor: appSurface(0xFF7B6BA0),
          duration: const Duration(milliseconds: 1200),
        ),
      );
    }
  }

  /// Kit display order: regular kits by number (K-1, K-2, ...), peanuts last.
  List<Kit> _orderedKits(Litter litter, List<Kit> kits) {
    int num(Kit k) => int.tryParse(k.id.replaceAll(RegExp(r'[^0-9]'), '')) ?? 9999;
    bool foster(Kit k) => k.id.startsWith('F-') || k.id.startsWith('foster_') ||
        (k.details ?? '').toLowerCase().contains('fostered from');
    final list = List<Kit>.from(kits);
    final original = {for (var i = 0; i < kits.length; i++) kits[i]: i};
    list.sort((a, b) {
      final pa = _isPeanutKit(litter, a) ? 1 : 0, pb = _isPeanutKit(litter, b) ? 1 : 0;
      if (pa != pb) return pa - pb;
      final fa = foster(a) ? 1 : 0, fb = foster(b) ? 1 : 0;
      if (fa != fb) return fa - fb;
      final c = num(a).compareTo(num(b));
      return c != 0 ? c : (original[a]! - original[b]!);
    });
    return list;
  }

  bool _isPeanutKit(Litter litter, Kit kit) {
    final detailsLower = (kit.details ?? '').toLowerCase();
    final colorLower = kit.color.trim().toLowerCase();
    if (detailsLower.contains('peanut') || colorLower == 'peanut') {
      return true;
    }
    final int peanuts = litter.peanutsProduced ?? 0;
    if (peanuts <= 0) return false;
    final ownKits = litter.kits.where((k) {
      final bool isFosteredIn = k.id.startsWith('F-') ||
          k.id.startsWith('foster_') ||
          (k.details != null && k.details!.toLowerCase().contains('fostered from'));
      return !isFosteredIn;
    }).toList();
    if (ownKits.isEmpty) return false;
    final bool anyExplicit = ownKits.any((k) =>
        (k.details ?? '').toLowerCase().contains('peanut') ||
        k.color.trim().toLowerCase() == 'peanut');
    if (anyExplicit) return false;
    final int idx = ownKits.indexOf(kit);
    if (idx == -1) return false;
    return idx >= (ownKits.length - peanuts).clamp(0, ownKits.length);
  }

  List<Kit> _getOrGenerateLitterKits(Litter litter) {
    final String lStatus = litter.status.toLowerCase().trim();
    if (litter.missedLitter == true || lStatus == 'missed' || lStatus == 'not taken') {
      return [];
    }
    if (litter.kits.isNotEmpty) {
      return List<Kit>.from(litter.kits);
    }
    final int count = (litter.aliveKits != null && litter.aliveKits! > 0)
        ? litter.aliveKits!
        : ((litter.totalKits != null && litter.totalKits! > 0)
            ? litter.totalKits!
            : litter.totalKitsCount);
    if (count <= 0) return [];
    final String defaultStatus = litter.status.toLowerCase() == 'weaned' ? 'Weaned' : 'Nursing';
    final int peanutsCount = (litter.peanutsProduced ?? 0).clamp(0, count);
    return List.generate(
      count,
      (i) {
        final bool isPeanut = peanutsCount > 0 && i >= count - peanutsCount;
        return Kit(
          id: 'K-${i + 1}',
          sex: 'U',
          color: 'Unknown',
          weight: 0.0,
          status: defaultStatus,
          details: isPeanut ? 'Peanut' : null,
        );
      },
    );
  }

  int _computeTotalBornCount(Litter litter) {
    if (litter.totalKits != null && litter.totalKits! > 0) {
      return litter.totalKits!;
    }
    if (litter.kits.isNotEmpty) {
      final ownKits = litter.kits.where((k) {
        final bool isFosteredIn = k.id.startsWith('foster_') ||
            k.id.startsWith('F-') ||
            (k.details != null && k.details!.toLowerCase().contains('fostered from'));
        return !isFosteredIn;
      }).toList();
      if (ownKits.isNotEmpty) {
        return ownKits.length + (litter.deadKits ?? 0);
      }
    }
    return (litter.aliveKits ?? 0) + (litter.deadKits ?? 0);
  }

  int _computeLiveKitCount(Litter litter) {
    if (litter.kits.isNotEmpty) {
      final ownKits = litter.kits.where((k) {
        final bool isFosteredIn = k.id.startsWith('foster_') ||
            k.id.startsWith('F-') ||
            (k.details != null && k.details!.toLowerCase().contains('fostered from'));
        return !isFosteredIn;
      }).toList();
      if (ownKits.isNotEmpty) {
        return ownKits.where((k) {
          final s = k.status.toLowerCase().trim();
          return s != 'dead' && s != 'died' && s != 'deceased';
        }).length;
      }
    }
    final born = litter.totalKits ?? 0;
    final dead = litter.deadKits ?? 0;
    if (litter.aliveKits != null && litter.aliveKits! > 0) return litter.aliveKits!;
    return (born - dead).clamp(0, born);
  }

  String _formatLitterCage(Litter litter, Rabbit? doeRabbit) {
    final String cage = litter.cage.trim().isNotEmpty
        ? litter.cage.trim()
        : (doeRabbit?.cage?.trim() ?? '');
    final String location = litter.location.trim().isNotEmpty
        ? litter.location.trim()
        : (doeRabbit?.location?.trim() ?? '');
    final parts = <String>[
      if (location.isNotEmpty) location,
      if (cage.isNotEmpty) cage,
    ];
    return parts.isNotEmpty ? parts.join(' • ') : '-';
  }

  Widget _buildLitterCard(Litter litter) {
    final bool isGoQu = _currentStage.toLowerCase() == 'growout' ||
        _currentStage.toLowerCase() == 'grow out' ||
        _currentStage.toLowerCase() == 'grow-out' ||
        _currentStage.toLowerCase() == 'quarantine';

    final List<Kit> allKits = _getOrGenerateLitterKits(litter);

    if (isGoQu) {
      // In Grow-Out and Quarantine, Only the kit that is moved there should be shown. See GoQuScreen.jpg
      final List<Kit> goQuKits = allKits.where((k) => _kitMatchesStage(k, litter)).toList();
      if (goQuKits.isEmpty) return const SizedBox.shrink();
      if (goQuKits.length == 1) {
        return _buildGoQuKitCard(litter, goQuKits.first);
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: goQuKits.map((k) => _buildGoQuKitCard(litter, k)).toList(),
      );
    }

    final isExpanded = _expandedLitters[litter.id] ?? false;
    final doeRabbit = _rabbitMap[litter.doeId];
    final buckRabbit = _rabbitMap[litter.buckId];
    final weanDate = _getEffectiveWeanDate(litter);
    final int weanWeeks = doeRabbit?.customWeanWeek ?? SettingsService.instance.weanAge;
    final int weanDays = weanWeeks * 7;
    final bool isWeanPassed = (litter.weanDate != null
            ? litter.weanDate!.isBefore(DateTime.now())
            : litter.ageDays >= weanDays) ||
        litter.status.toLowerCase() == 'weaned';
    final int born = _computeTotalBornCount(litter);
    final int alive = _computeLiveKitCount(litter);

    final String lStatus = litter.status.toLowerCase().trim();
    final bool isMissedLitter = litter.missedLitter == true ||
        (born == 0 && alive == 0 && litter.kits.isEmpty) ||
        lStatus == 'missed' ||
        lStatus == 'not taken';
    final bool isLitterCulled = !isMissedLitter && (lStatus == 'cull' || lStatus == 'culled');
    final bool hasFosteredKits = litter.kits.any((k) =>
        k.status.toLowerCase() == 'fostered' ||
        (k.details != null && k.details!.toLowerCase().contains('fostered to')));
    final bool hasSoldKits = litter.kits.any((k) => k.status.toLowerCase().trim() == 'sold');
    final bool allNonDeadKitsSold = litter.kits.isNotEmpty &&
        hasSoldKits &&
        litter.kits.every((k) {
          final s = k.status.toLowerCase().trim();
          return s == 'sold' ||
              s == 'dead' ||
              s == 'died' ||
              s == 'deceased' ||
              s == 'cull' ||
              s == 'culled' ||
              s == 'fostered';
        });
    final bool isLitterSold = !isMissedLitter &&
        !isLitterCulled &&
        (lStatus == 'sold' || allNonDeadKitsSold);
    final bool allKitsDead = (litter.kits.isNotEmpty &&
            litter.kits.every((k) {
              final s = k.status.toLowerCase().trim();
              return s == 'dead' || s == 'died' || s == 'deceased';
            })) ||
        (litter.kits.isEmpty && born > 0 && (litter.deadKits ?? 0) >= born && (litter.aliveKits ?? 0) == 0);
    final bool isLitterDied = !isMissedLitter &&
        !isLitterCulled &&
        !isLitterSold &&
        !hasFosteredKits &&
        (lStatus == 'died' || lStatus == 'dead' || allKitsDead);

    // In ALL, NURSING, WEANED, ARCHIVE: when Litter ID is clicked, ALL THE KITS SHOULD BE SHOWN
    // In WEANED stage or weaned litter: Foster Mom must have only her own kits under her, NOT fostered kits.
    final List<Kit> displayKits = (_currentStage.toLowerCase() == 'weaned' || litter.status.toLowerCase() == 'weaned')
        ? allKits.where((k) {
            final bool isFosteredIn = k.id.startsWith('foster_') ||
                k.id.startsWith('F-') ||
                (k.details != null && k.details!.toLowerCase().contains('fostered from'));
            return !isFosteredIn;
          }).toList()
        : allKits;

    return Container(
      margin: const EdgeInsets.only(bottom: 12, left: 4, right: 4),
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: appSurface(0xFFE5E5EA)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
      child: Column(
        children: [
          // 1. Top Section: Full-width Doe name above, [Doe photo | Info | Buck photo], Full-width Buck name below
          Container(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: _buildParentNameText(doeRabbit, litter.dam, true, textAlign: TextAlign.left),
                ),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Doe (Mother) Avatar - Left
                    _buildCircularAvatar(litter.doeId),
                    const SizedBox(width: 8),
                    // Center Info: DOB, Born/Alive, Age/Wean OR Missed/Culled/Died
                    Expanded(
                      child: Column(
                        children: [
                          if (isMissedLitter)
                            Padding(
                              padding: EdgeInsets.only(top: 2),
                              child: Text(
                                'Missed Litter',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF555555),
                                ),
                                textAlign: TextAlign.center,
                              ),
                            )
                          else if (isLitterCulled)
                            Padding(
                              padding: EdgeInsets.only(top: 2),
                              child: Text(
                                'Litter Culled',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF555555),
                                ),
                                textAlign: TextAlign.center,
                              ),
                            )
                          else if (isLitterDied)
                            Padding(
                              padding: EdgeInsets.only(top: 2),
                              child: Text(
                                'Litter Died',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF555555),
                                ),
                                textAlign: TextAlign.center,
                              ),
                            )
                          else ...[
                            Text(
                              'DOB: ${_formatNurseryDate(litter.kindleDate ?? litter.dob)}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: appColor(0xFF555555),
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              'Born: $born  Alive: $alive',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: appColor(0xFF555555),
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              'Age: ${_formatNurseryAge(litter)}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: appColor(0xFF555555),
                              ),
                              textAlign: TextAlign.center,
                            ),
                            if (!(isLitterSold ||
                                _currentStage.toLowerCase() == 'archive' ||
                                _currentStage.toLowerCase() == 'weaned' ||
                                _currentStage.toLowerCase() == 'growout' ||
                                _currentStage.toLowerCase() == 'grow out' ||
                                _currentStage.toLowerCase() == 'grow-out' ||
                                _currentStage.toLowerCase() == 'quarantine' ||
                                isWeanPassed)) ...[
                              const SizedBox(height: 1),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    'Wean: ',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: appColor(0xFF555555),
                                    ),
                                  ),
                                  Text(
                                    _formatNurseryDate(weanDate),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: !isWeanPassed
                                          ? appColor(0xFFE53935)
                                          : appColor(0xFF2E7B32),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Buck (Father) Avatar - Right
                    _buildCircularAvatar(litter.buckId),
                  ],
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: _buildParentNameText(buckRabbit, litter.sire, false, textAlign: TextAlign.right),
                ),
              ],
            ),
          ),

          const SizedBox(height: 2),

          // 2. Info Section (Bred/Cage/Stethoscope, 3 dots, Litter ID expander)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: kNeutral200,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kNeutral300),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Left Column: Bred, Due (if missed), Cage, Stethoscope button
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (isMissedLitter) ...[
                              Text(
                                'Due: ${_formatNurseryDate(litter.dueDate ?? litter.kindleDate ?? litter.dob)}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: appColor(0xFF555555),
                                ),
                              ),
                              const SizedBox(height: 1),
                            ],
                            Text(
                              'Bred: ${_formatNurseryDate(litter.breedDate)}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: appColor(0xFF555555),
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              'Cage: ${_formatLitterCage(litter, doeRabbit)}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: appColor(0xFF555555),
                              ),
                            ),
                            if (!isMissedLitter) ...[
                              const SizedBox(height: 6),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  FocusScope.of(context).unfocus();
                                  setState(() {
                                    _expandedStethoscopeLitterId =
                                        _expandedStethoscopeLitterId == litter.id ? null : litter.id;
                                  });
                                },
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: appSurface(0xFF1D5EA8),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Center(
                                    child: Icon(
                                      PhosphorIcons.stethoscope(PhosphorIconsStyle.bold),
                                      size: 16,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // Right Column: 3 dots at top, Litter ID pill at bottom aligned with Stethoscope
                      Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () async {
                              _searchFocusNode.canRequestFocus = false;
                              FocusScope.of(context).unfocus();
                              await _showLitterActions(litter);
                            },
                            child: Padding(
                              padding: EdgeInsets.only(top: 2, right: 4),
                              child: Icon(Icons.more_horiz, size: 22, color: appColor(0xFF787774)),
                            ),
                          ),
                          // Place litter ID here with v/arrow toggle
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              FocusScope.of(context).unfocus();
                              setState(() {
                                final wasOpen = _expandedLitters[litter.id] ?? false;
                                _expandedLitters.clear(); // Auto-retract previous open litters
                                if (!wasOpen) {
                                  _expandedLitters[litter.id] = true;
                                }
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: kAppCardWhite,
                                border: Border.all(color: appSurface(0xFFE5E5EA)),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    litter.id,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: appColor(0xFF7B6BA0),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                                    size: 15,
                                    color: appColor(0xFF7B6BA0),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                ),
                if (isExpanded) ...[
                  const Divider(height: 20),
                  if (!isMissedLitter) ...[
                    if (displayKits.isEmpty)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 8.0, horizontal: 14.0),
                        child: Text('No kits in this litter', style: TextStyle(color: kNeutral500, fontSize: 12)),
                      )
                    else
                      ..._orderedKits(litter, displayKits)
                          .asMap()
                          .entries
                          .map((e) => _buildKitRow(litter, e.value, index: e.key))
                          .toList(),
                    const SizedBox(height: 8),
                  ],
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: _buildLitterNotesBox(litter),
                  ),
                ],
              ],
            ),
          ),
          if (_expandedStethoscopeLitterId == litter.id) _buildLitterMedicationDropdown(litter),
        ],
      ),
    );
  }

  Widget _buildLitterMedicationDropdown(Litter litter) {
    final DateTime dob = litter.kindleDate ?? litter.dob;
    final Set<String> checkedKeys = _litterMedChecks[litter.id] ?? const <String>{};
    const items = <({String key, String label, int offsetDays})>[
      (key: 'clean_litter_1w', label: 'Clean Litter box 1 wk', offsetDays: 7),
      (key: 'deworming_4w', label: 'Deworming 4 Wks', offsetDays: 28),
      (key: 'coccidiosis_4w', label: 'Coccidiosis 4 Wks', offsetDays: 28),
      (key: 'mites_4w', label: 'Mites 4 Wks', offsetDays: 28),
      (key: 'deworming_8w', label: 'Deworming 8 Wks', offsetDays: 56),
      (key: 'coccidiosis_8w', label: 'Coccidiosis 8 Wks', offsetDays: 56),
      (key: 'mites_8w', label: 'Mites 8 Wks', offsetDays: 56),
    ];

    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      decoration: BoxDecoration(
        color: appSurface(0xFFEEDAFE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: appSurface(0xFFD6C2EC)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _expandedStethoscopeLitterId = null),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Icon(Icons.close, size: 16, color: appColor(0xFF4A3E6D)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...items.map((item) {
            final bool isDone = checkedKeys.contains(item.key);
            final String scheduledDate = FormatUtils.formatDate(dob.add(Duration(days: item.offsetDays)));
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              // Long press to tick / untick so it can't be changed by accident
              onLongPress: () {
                HapticFeedback.mediumImpact();
                _toggleLitterMedCheck(litter.id, item.key);
              },
              child: Container(
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: kAppCardWhite,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: appSurface(0xFFE5DEEC)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: appColor(0xFF3A3A3C),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: Text(
                        scheduledDate,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: appColor(0xFF3A3A3C),
                        ),
                      ),
                    ),
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isDone ? appSurface(0xFF9E5EB4) : Colors.transparent,
                        border: Border.all(
                          color: appSurface(0xFF9E5EB4),
                          width: 1.5,
                        ),
                      ),
                      child: isDone
                          ? const Icon(Icons.check, size: 14, color: Colors.white)
                          : null,
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildGoQuKitCard(Litter litter, Kit kit) {
    final doeRabbit = _rabbitMap[litter.doeId];
    final buckRabbit = _rabbitMap[litter.buckId];
    final int born = _computeTotalBornCount(litter);
    final int alive = _computeLiveKitCount(litter);
    final String expandKey = '${litter.id}_${kit.id}';
    final bool isKitExpanded = _expandedLitters[expandKey] ?? false;
    final String displayKitId = _getKitDisplayTag(litter, kit);

    return Container(
      margin: const EdgeInsets.only(bottom: 12, left: 4, right: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1. Main Card (Parents + Kit row)
          Container(
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: appSurface(0xFFE5E5EA)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top Parents Header (Doe photo, Doe name, Buck name, DOB, Age, Buck photo)
                Row(
                  children: [
                    // Doe (Mother) Avatar - Left
                    _buildCircularAvatar(litter.doeId),
                    const SizedBox(width: 8),
                    // Center Info
                    Expanded(
                      child: Column(
                        children: [
                          _buildParentNameText(doeRabbit, litter.dam, true),
                          const SizedBox(height: 1),
                          _buildParentNameText(buckRabbit, litter.sire, false),
                          const SizedBox(height: 3),
                          Text(
                            'DOB: ${_formatNurseryDate(litter.dob ?? litter.kindleDate)}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: appColor(0xFF555555),
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 1),
                          Text(
                            'Age: ${_formatNurseryAge(litter)}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: appColor(0xFF555555),
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Buck (Father) Avatar - Right
                    _buildCircularAvatar(litter.buckId),
                  ],
                ),
                const SizedBox(height: 14),
                // Kit row: [K-1] Broken Blue ♂ ⋮ [L-098 ∨]
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      // Kit tag pill [K-1]
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: appSurface(0xFFEDE5FA),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          displayKitId,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF7B6BA0),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      // Kit Color, Gender, Weight, and Details
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    kit.color.isNotEmpty ? kit.color : 'Unknown',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: appColor(0xFF555555),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  kit.sex == 'M'
                                      ? PhosphorIcons.genderMale(PhosphorIconsStyle.bold)
                                      : (kit.sex == 'F'
                                          ? PhosphorIcons.genderFemale(PhosphorIconsStyle.bold)
                                          : PhosphorIcons.genderIntersex(PhosphorIconsStyle.bold)),
                                  size: 15,
                                  color: kit.sex == 'M'
                                      ? kBlueDeep
                                      : (kit.sex == 'F' ? kPinkDeep : kLilacDeep),
                                ),
                              ],
                            ),
                            if (kit.weight > 0)
                              Text(
                                'Weight: ${FormatUtils.formatWeight(kit.weight)}',
                                style: TextStyle(fontSize: 11, color: kNeutral500, fontWeight: FontWeight.w500),
                              ),
                            if (kit.details != null && kit.details!.isNotEmpty)
                              ...FormatUtils.formatDisplayKitDetails(kit.details)
                                  .split('•')
                                  .map((p) => p.trim())
                                  .where((p) => p.isNotEmpty)
                                  .map((part) => Text(
                                        '• $part',
                                        style: TextStyle(fontSize: 11, color: appColor(0xFF7B6BA0), fontWeight: FontWeight.w600),
                                      )),
                          ],
                        ),
                      ),
                      // 3-dots kit profile actions
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _showKitActions(litter, kit),
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Icon(
                            Icons.more_vert,
                            size: 20,
                            color: appColor(0xFF787774),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      // [L-098 ∨] toggle button
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          FocusScope.of(context).unfocus();
                          setState(() {
                            final wasOpen = _expandedLitters[expandKey] ?? false;
                            _expandedLitters.clear();
                            if (!wasOpen) {
                              _expandedLitters[expandKey] = true;
                            }
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: kAppCardWhite,
                            border: Border.all(color: appSurface(0xFFE5E5EA)),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                litter.id,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF7B6BA0),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                isKitExpanded
                                    ? Icons.keyboard_arrow_up
                                    : Icons.keyboard_arrow_down,
                                size: 15,
                                color: appColor(0xFF7B6BA0),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 2. Expanded box below: Born: 7 Alive: 7, Cage: 001
          if (isKitExpanded) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: kAppCardWhite,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: appSurface(0xFFE5E5EA)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.04),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Born: $born  Alive: $alive',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: appColor(0xFF555555),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Cage: ${_formatLitterCage(litter, _rabbitMap[litter.doeId])}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: appColor(0xFF555555),
                          ),
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () async {
                      _searchFocusNode.canRequestFocus = false;
                      FocusScope.of(context).unfocus();
                      await _showLitterActions(litter);
                    },
                    child: Padding(
                      padding: EdgeInsets.only(top: 2, right: 2),
                      child: Icon(Icons.more_horiz, size: 20, color: appColor(0xFF787774)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLitterNotesBox(Litter litter) {
    final hasNotes = litter.notes != null && litter.notes!.trim().isNotEmpty;
    if (!hasNotes) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: appSurface(0xFFE8DFFA), width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF7B6BA0).withValues(alpha: 0.04),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Text(
              litter.notes!.trim(),
              style: TextStyle(
                fontSize: 12.5,
                color: appColor(0xFF333333),
                fontWeight: FontWeight.w500,
                height: 1.3,
              ),
            ),
          ),
          Positioned(
            left: 10,
            top: -8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              color: appSurface(0xFFF7F3FB),
              child: Text(
                'Notes',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: appColor(0xFF4A3E6D),
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCircularAvatar(String? rabbitId) {
    return FutureBuilder<Rabbit?>(
      future: rabbitId != null ? _db.getRabbit(rabbitId) : null,
      builder: (context, snapshot) {
        final rabbit = snapshot.data;
        if (rabbit != null && rabbit.photos != null && rabbit.photos!.isNotEmpty) {
          return DarkModeGuard(child: Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: appSurface(0xFFE5E5EA), width: 1.2),
              image: DecorationImage(
                image: FileImage(File(rabbit.photos!.first)),
                fit: BoxFit.cover,
              ),
              boxShadow: [
                BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 3, offset: const Offset(0, 1)),
              ],
            ),
          ));
        }
        return Container(
          width: 62,
          height: 62,
          decoration: BoxDecoration(
            color: kAppCardWhite,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: appSurface(0xFFE5E5EA), width: 1.2),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'assets/images/profilelogo.png',
              fit: BoxFit.contain,
            ),
          ),
        );
      },
    );
  }

  Widget _buildChipStatus(String status) {
    final config = _getStatusConfig(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: config.bgColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        status,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: config.textColor),
      ),
    );
  }

  Widget _defaultLitterAvatar() {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(22),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Image.asset(
          'assets/images/profilelogo.png',
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  Widget _buildRoundedStatusBadge(String status) {
    final config = _getStatusConfig(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: config.bgColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        status,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: config.textColor),
      ),
    );
  }

  Widget _buildViewKitsButton(Litter litter, bool isExpanded) {
    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        setState(() => _expandedLitters[litter.id] = !isExpanded);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: kAppCardWhite,
          border: Border.all(color: appSurface(0xFFEEEEEE)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isExpanded ? 'Hide kits' : 'View kits',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: appColor(0xFF777777)),
            ),
            const SizedBox(width: 4),
            Icon(
              isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
              size: 16,
              color: appColor(0xFF777777),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildParentRow(Litter litter) {
    return Row(
      children: [
        Icon(PhosphorIcons.genderFemale(PhosphorIconsStyle.bold), size: 12, color: kPinkDeep.withOpacity(0.7)),
        const SizedBox(width: 4),
        Text(litter.dam, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kNeutral700)),
        const SizedBox(width: 8),
        Icon(PhosphorIcons.genderMale(PhosphorIconsStyle.bold), size: 12, color: kBlueDeep.withOpacity(0.7)),
        const SizedBox(width: 4),
        Text(litter.sire, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kNeutral700)),
      ],
    );
  }

  Widget _buildMetaGrid(Litter litter) {
    return Row(
      children: [
        _buildMetaItem(PhosphorIcons.calendar(PhosphorIconsStyle.bold), _formatTileDate(litter.dob)),
        const SizedBox(width: 12),
        _buildMetaItem(PhosphorIcons.house(PhosphorIconsStyle.bold), litter.location.isNotEmpty ? litter.location : 'No Location'),
        const SizedBox(width: 12),
        _buildMetaItem(PhosphorIcons.hash(PhosphorIconsStyle.bold), 'Size: ${litter.totalKitsCount}'),
      ],
    );
  }

  Widget _buildMetaItem(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: kLilacDeep.withOpacity(0.5)),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: kNeutral500)),
      ],
    );
  }

  List<Widget> _buildStatusBadges(Litter litter) {
    return litter.distinctStatuses.map((status) {
      final config = _getStatusConfig(status);
      return Container(
        margin: const EdgeInsets.only(left: 4),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: config.bgColor, borderRadius: BorderRadius.circular(100)),
        child: Text(status.toUpperCase(), style: TextStyle(fontSize: 8, fontWeight: FontWeight.w800, color: config.textColor, letterSpacing: 0.2)),
      );
    }).toList();
  }

  _StatusConfig _getStatusConfig(String status) {
    switch (status.toLowerCase()) {
      case 'nursing':
        return _StatusConfig(bgColor: kLilacWash, textColor: kLilacDeep);
      case 'weaned':
        return _StatusConfig(bgColor: kBlueWash, textColor: kBlueDeep);
      case 'growout':
        return _StatusConfig(bgColor: kPinkWash, textColor: kPinkDeep);
      case 'mature':
        return _StatusConfig(bgColor: appColor(0xFFE0F2F1), textColor: appColor(0xFF00695C));
      case 'sold':
        return _StatusConfig(bgColor: kNeutral200, textColor: kNeutral600);
      case 'butchered':
        return _StatusConfig(bgColor: kPinkWash, textColor: kPinkDeep);
      case 'dead':
        return _StatusConfig(bgColor: kPinkWash, textColor: appColor(0xFFB71C1C));
      case 'quarantine':
        return _StatusConfig(bgColor: appColor(0xFFFFF3E0), textColor: appColor(0xFFEF6C00));
      default:
        return _StatusConfig(bgColor: kNeutral100, textColor: kNeutral500);
    }
  }

  Widget _buildKitRow(Litter litter, Kit kit, {int index = 0}) {
    final String kStatus = kit.status.toLowerCase().trim();
    final bool isFosteredIn = kit.id.startsWith('F-') ||
        kit.id.startsWith('foster_') ||
        (kit.details != null && kit.details!.toLowerCase().contains('fostered from'));
    final bool isFosteredOut = kStatus == 'fostered' ||
        (kit.details != null && kit.details!.toLowerCase().contains('fostered to'));

    final bool isReserved = kStatus == 'reserved' || (kit.details != null && kit.details!.toLowerCase().contains('reserved:'));
    final bool isOutcome = !isFosteredOut && [
      'sold',
      'butchered',
      'dead',
      'died',
      'deceased',
      'cull',
      'culled',
    ].contains(kStatus);
    final bool isGrowOut = kStatus == 'growout' || kStatus == 'grow out' || kStatus == 'grow-out';
    final bool isQuarantine = kStatus == 'quarantine';
    final bool isPromoted = _isKitPromoted(kit);
    final bool showBadge = isOutcome || isGrowOut || isQuarantine || isReserved || isPromoted;
    final bool isDead = kStatus == 'dead' || kStatus == 'died' || kStatus == 'deceased';
    final bool isPeanut = _isPeanutKit(litter, kit);
    final bool isDeadPeanut = isDead && isPeanut;

    String displayKitId;
    if (isFosteredIn) {
      final fosteredKitsInLitter = litter.kits.where((k) =>
        k.id.startsWith('F-') ||
        k.id.startsWith('foster_') ||
        (k.details != null && k.details!.toLowerCase().contains('fostered from'))
      ).toList();
      final fosterIndex = fosteredKitsInLitter.indexOf(kit) + 1;
      displayKitId = 'F-${fosterIndex > 0 ? fosterIndex : 1}';
    } else {
      final numericPart = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
      displayKitId = 'K-${numericPart.isEmpty ? (litter.kits.indexOf(kit) + 1) : numericPart}';
    }

    return InkWell(
      onTap: () => _openKitDetail(litter, kit),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: kNeutral200)),
          // Alternate rows: white / light grey
          color: index.isOdd ? appSurface(0xFFF4F4F7) : appSurface(0xFFFFFFFF),
        ),
        child: Row(
          // Kit tag lines up with the kit name (first line), not the middle
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Clean kit label: NO border box, moved to the left
            SizedBox(
              width: 32,
              child: Text(
                displayKitId,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isFosteredIn
                      ? appColor(0xFF7B6BA0)
                      : (isOutcome ? kNeutral600 : appColor(0xFF4A4A4E)),
                  letterSpacing: -0.2,
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Kit details: flexible and allows color on one line
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          (isPeanut && (isDeadPeanut || kit.color.trim().isEmpty || kit.color.trim().toLowerCase() == 'unknown'))
                              ? 'Peanut'
                              : (kit.color.isNotEmpty ? kit.color : 'Unknown'),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: isOutcome ? kNeutral600 : appColor(0xFF37352F),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!isDeadPeanut) ...[
                        const SizedBox(width: 4),
                        Icon(
                          kit.sex == 'M' ? PhosphorIcons.genderMale(PhosphorIconsStyle.bold) : (kit.sex == 'F' ? PhosphorIcons.genderFemale(PhosphorIconsStyle.bold) : PhosphorIcons.genderIntersex(PhosphorIconsStyle.bold)),
                          size: 14,
                          color: kit.sex == 'M' ? kBlueDeep : (kit.sex == 'F' ? kPinkDeep : kLilacDeep),
                        ),
                      ],
                    ],
                  ),
                  if (kit.weight > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '• Weight: ${FormatUtils.formatWeight(kit.weight)}',
                        style: TextStyle(fontSize: 11, color: appColor(0xFF7B6BA0), fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (!isDead)
                    for (final line in _kitMedLines(litter, kit))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '• $line',
                          style: TextStyle(fontSize: 11, color: appColor(0xFF7B6BA0), fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  if ((kit.details != null && kit.details!.isNotEmpty) || (isPeanut && !isDeadPeanut)) ...[
                    Builder(
                      builder: (context) {
                        final displayDetails = FormatUtils.formatDisplayKitDetails(kit.details);
                        if (!isPeanut &&
                            (displayDetails.isEmpty ||
                                (kit.status.toLowerCase().trim() == 'sold' && displayDetails.toLowerCase() == 'sold'))) {
                          return const SizedBox.shrink();
                        }
                        final detailParts = displayDetails
                            .split('•')
                            .map((p) => p.trim())
                            .where((p) => p.isNotEmpty)
                            .toList();
                        if (isPeanut) {
                          // The name already says "Peanut": drop the word from the
                          // detail lines and keep only the date, e.g. "Nov 22, 2026".
                          final cleaned = <String>[];
                          for (final part in detailParts) {
                            var t = part.replaceAll(RegExp(r'peanut', caseSensitive: false), '').trim();
                            t = t.replaceAllMapped(RegExp(r'^\((.*)\)$'), (m) => m.group(1) ?? '').trim();
                            final lower = t.toLowerCase();
                            if (t.isEmpty || lower == 'deceased' || lower == 'dead' || lower == 'died') continue;
                            cleaned.add(t);
                          }
                          detailParts
                            ..clear()
                            ..addAll(cleaned);
                        }
                        if (detailParts.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: detailParts
                                .map((part) => Text(
                                      '• $part',
                                      style: TextStyle(fontSize: 11, color: appColor(0xFF7B6BA0), fontWeight: FontWeight.w600),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ))
                                .toList(),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            // Right badge and actions: moved slightly to the right with compact spacing
            if (showBadge) ...[
              _buildOutcomeBadge(kit.status, litter, kit),
              const SizedBox(width: 4),
            ],
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _showKitActions(litter, kit),
              child: Padding(
                padding: EdgeInsets.only(left: 2, right: 0, top: 2, bottom: 2),
                child: Icon(Icons.chevron_right, size: 22, color: appColor(0xFF787774)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUniformKitBadge({
    required String label,
    required Color bgColor,
    Color textColor = Colors.white,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
  }) {
    final badge = Container(
      width: 56,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.15),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w900,
          color: textColor,
          letterSpacing: 0.4,
          height: 1.0,
        ),
      ),
    );
    if (onTap == null && onLongPress == null) return badge;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: badge,
    );
  }

  Widget _buildOutcomeBadge(String status, [Litter? litter, Kit? kit]) {
    final s = status.toLowerCase();
    final bool isReserved = s == 'reserved' || (kit != null && kit.details != null && kit.details!.toLowerCase().contains('reserved:'));
    final bool isGrowOut = s == 'growout' || s == 'grow out' || s == 'grow-out';

    if (isGrowOut && isReserved) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildUniformKitBadge(
            label: 'GROW',
            bgColor: appSurface(0xFF7B6BA0),
            textColor: Colors.white,
          ),
          const SizedBox(width: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (litter != null && kit != null) {
                _showKitActions(litter, kit);
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
              decoration: BoxDecoration(
                color: appSurface(0xFF2E7D32),
                borderRadius: BorderRadius.circular(5),
              ),
              child: const Text(
                'RESERVED',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (isReserved) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (litter != null && kit != null) {
            _showKitActions(litter, kit);
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
          decoration: BoxDecoration(
            color: appSurface(0xFF2E7D32),
            borderRadius: BorderRadius.circular(5),
          ),
          child: const Text(
            'RESERVED',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: 0.4,
            ),
          ),
        ),
      );
    }

    if (isGrowOut) {
      return _buildUniformKitBadge(
        label: 'GROW',
        bgColor: appSurface(0xFF7B6BA0),
        textColor: Colors.white,
      );
    }

    if (s == 'quarantine') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
        decoration: BoxDecoration(
          color: appSurface(0xFFFFF3E0),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: appSurface(0xFFFFCC80), width: 0.8),
        ),
        child: Text(
          'QUARANTINE',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: appColor(0xFFEF6C00),
            letterSpacing: 0.4,
          ),
        ),
      );
    }
    if (s == 'sold') {
      return _buildUniformKitBadge(
        label: 'SOLD',
        bgColor: appSurface(0xFF1E1E24),
        onTap: (litter != null && kit != null) ? () => _showKitActions(litter, kit) : null,
      );
    }

    if (s == 'cull' || s == 'culled') {
      return _buildUniformKitBadge(
        label: 'CULL',
        bgColor: appSurface(0xFFD32F2F),
        onTap: (litter != null && kit != null) ? () => _showReverseKitDiedDialog(litter, kit) : null,
        onLongPress: (litter != null && kit != null) ? () => _showReverseKitDiedDialog(litter, kit) : null,
      );
    }

    if (kit != null && _isKitPromoted(kit)) {
      final bool isBuck = (kit.sex.toUpperCase() == 'M' || kit.sex.toLowerCase() == 'buck');
      final Color bgColor = isBuck ? appSurface(0xFF4AA8E8) : appSurface(0xFFEC6FA7);
      return _buildUniformKitBadge(
        label: 'HERD',
        bgColor: bgColor,
        textColor: Colors.white,
      );
    }

    if (s == 'dead' || s == 'died' || s == 'deceased') {
      return _buildUniformKitBadge(
        label: 'DIED',
        bgColor: appSurface(0xFFD32F2F),
        onTap: (litter != null && kit != null) ? () => _showReverseKitDiedDialog(litter, kit) : null,
        onLongPress: (litter != null && kit != null) ? () => _showReverseKitDiedDialog(litter, kit) : null,
      );
    }
    final config = _getStatusConfig(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: config.bgColor, borderRadius: BorderRadius.circular(6)),
      child: Text(status.toUpperCase(), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: config.textColor)),
    );
  }

  bool _isKitPromoted(Kit kit) {
    final s = kit.status.toLowerCase().trim();
    final d = (kit.details ?? '').toLowerCase();
    return s == 'promoted' || s == 'herd' || s == 'added to herd' || d.contains('added to herd');
  }

  Widget _buildStandardKitCard(Litter litter, Kit kit) {
    final bool isMale = kit.sex == 'M';
    final bool isFemale = kit.sex == 'F';
    final Color headerColor = isMale ? kBlueLight : (isFemale ? kPinkLight : kLilacLight);
    final Color genderColor = isMale ? kBlueDeep : (isFemale ? kPinkDeep : kLilacDeep);
    final IconData genderIcon = isMale ? Icons.male : (isFemale ? Icons.female : Icons.help_outline);

    final kitIndex = (litter.kits.indexOf(kit) + 1).toString().padLeft(2, '0');
    final String displayId = '${litter.id} ($kitIndex)';

    return Container(
      margin: const EdgeInsets.only(bottom: 12, left: 4, right: 4),
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: appSurface(0xFFE5E5EA)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(4),
      child: Column(
        children: [
          // 1. Colored Header (Gender Tinted)
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            decoration: BoxDecoration(
              color: headerColor,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Kit Avatar
                _buildKitAvatar(litter, kit),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$displayId  -  ${kit.color}',
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: appColor(0xFF555555)),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Icon(genderIcon, size: 16, color: genderColor),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: () => _showKitActions(litter, kit),
                            child: Icon(Icons.more_horiz, size: 22, color: appColor(0xFF787774)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${litter.doeName} X ${litter.buckName}',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: appColor(0xFFB388FF)),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Born ${_formatTileDate(litter.dob)}',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: appColor(0xFF555555)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 3),

          // 2. Middle Stats Section (Grey)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: kNeutral200,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kNeutral300),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cage: ${_formatLitterCage(litter, _rabbitMap[litter.doeId])}',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: appColor(0xFF555555)),
                ),
                const SizedBox(height: 2),
                Text(
                  'Age:  ${_ageString(litter.ageDays, dob: litter.dob ?? litter.kindleDate)}',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: appColor(0xFF555555)),
                ),
                const SizedBox(height: 2),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Wean Dt.: ${_formatTileDate(_getEffectiveWeanDate(litter))}',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: appColor(0xFF555555)),
                    ),
                    if (kit.weight > 0)
                      Text(
                        '${kit.weight} ${FormatUtils.weightUnit}',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: appColor(0xFF777777)),
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 3),

          // 3. Bottom Actions Section (White)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: appSurface(0xFFF3F3F3)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildChipStatus(kit.status),
                      if (kit.details != null && kit.details!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          FormatUtils.formatDisplayKitDetails(kit.details),
                          style: TextStyle(fontSize: 11, color: appColor(0xFFAAAAAA), fontWeight: FontWeight.w500),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                _buildViewLitterButton(litter),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKitAvatar(Litter litter, Kit kit) {
    if (kit.imagePath != null && kit.imagePath!.isNotEmpty) {
      return DarkModeGuard(child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.file(
          File(kit.imagePath!),
          width: 58,
          height: 58,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _defaultKitPlaceholder(),
        ),
      ));
    }
    return _defaultKitPlaceholder();
  }

  Widget _defaultKitPlaceholder() {
    return Container(
      width: 58,
      height: 58,
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.asset(
          'assets/images/profilelogo.png',
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  Widget _buildViewLitterButton(Litter litter) {
    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        setState(() {
          _expandedLitters[litter.id] = true;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: kAppCardWhite,
          border: Border.all(color: appSurface(0xFFEEEEEE)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'View Litter',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: appColor(0xFF777777)),
            ),
            SizedBox(width: 4),
            Icon(Icons.keyboard_arrow_down, size: 16, color: appColor(0xFF777777)),
          ],
        ),
      ),
    );
  }

  Widget _buildKitAvatarHighRes(Kit kit) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(12),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.asset(
          'assets/images/profilelogo.png',
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  Widget _buildKitAvatarMini(Kit kit) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(8),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.asset(
          'assets/images/profilelogo.png',
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  Widget _buildKitMeta(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: kNeutral400),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: kNeutral500)),
      ],
    );
  }

  Widget _buildLitterActionButtons(Litter litter) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Expanded(child: _buildSmallActionBtn(icon: PhosphorIcons.pencilSimple(PhosphorIconsStyle.bold), label: 'Edit', onTap: () => _showEditLitterDialog(litter))),
          const SizedBox(width: 8),
          Expanded(child: _buildSmallActionBtn(icon: PhosphorIcons.plusCircle(PhosphorIconsStyle.bold), label: 'Add Kit', onTap: () => _showAddKitDialog(litter))),
          const SizedBox(width: 8),
          _buildIconButton(icon: PhosphorIcons.dotsThreeOutlineVertical(PhosphorIconsStyle.bold), onTap: () => _showLitterActions(litter)),
        ],
      ),
    );
  }

  Widget _buildSmallActionBtn({required IconData icon, required String label, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 32,
        decoration: BoxDecoration(color: kAppCardWhite, borderRadius: BorderRadius.circular(12), border: Border.all(color: kNeutral300)),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: kNeutral600),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kNeutral700)),
          ],
        ),
      ),
    );
  }

  Widget _buildIconButton({required IconData icon, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(color: kAppCardWhite, borderRadius: BorderRadius.circular(12), border: Border.all(color: kNeutral300)),
        child: Icon(icon, size: 16, color: kNeutral600),
      ),
    );
  }

  String _formatTileDate(DateTime date) {
    return FormatUtils.formatDate(date);
  }

  bool _kitMatchesStage(Kit kit, [Litter? litter]) {
    final status = kit.status.trim().toLowerCase();
    final stage = _currentStage.trim().toLowerCase();
    final bool isArchiveStatus = kit.isArchived ||
        status == 'sold' ||
        status == 'dead' ||
        status == 'died' ||
        status == 'deceased' ||
        status == 'cull' ||
        status == 'culled' ||
        status == 'butchered';

    if (stage == 'all') return true;
    if (stage == 'archive') return isArchiveStatus;

    // Archived kits must NEVER appear in active stages
    if (isArchiveStatus) return false;

    // Kits moved to Herd must NEVER appear in Nursery active stages (Grow-Out, Weaned, Nursing, Quarantine)
    final bool isPromoted = status == 'promoted' || status == 'herd' || status == 'added to herd';
    if (isPromoted) return false;

    // Kit explicitly assigned to a stage
    if (status == 'quarantine') return stage == 'quarantine';
    if (status == 'growout' || status == 'grow out' || status == 'grow-out') {
      return stage == 'growout' || stage == 'grow out' || stage == 'grow-out';
    }
    if (status == 'weaned') return stage == 'weaned';
    if (status == 'nursing' || status == 'fostered') return stage == 'nursing';

    // If kit status is not explicitly set or is default/active, determine from litter status & wean age
    if (litter != null) {
      final lStatus = litter.status.toLowerCase().trim();
      final doe = _rabbitMap[litter.doeId];
      final int weanWeeks = doe?.customWeanWeek ?? SettingsService.instance.weanAge;
      final int weanDays = weanWeeks * 7;
      final bool isWeanPassed = (litter.weanDate != null
              ? litter.weanDate!.isBefore(DateTime.now())
              : litter.ageDays >= weanDays) ||
          lStatus == 'weaned';

      if (lStatus == 'quarantine') return stage == 'quarantine';
      if (lStatus == 'growout' || lStatus == 'grow out' || lStatus == 'grow-out') {
        return stage == 'growout' || stage == 'grow out' || stage == 'grow-out';
      }
      if (lStatus == 'nursing') return stage == 'nursing';
      if (isWeanPassed || lStatus == 'weaned') {
        return stage == 'weaned';
      }
      return stage == 'nursing';
    }

    if (stage == 'weaned') return status == 'weaned';
    if (stage == 'nursing') return status == 'nursing' || status == 'fostered' || status == '' || status == 'active';

    return status == stage;
  }

  void _openKitDetail(Litter litter, Kit kit) => _showKitActions(litter, kit);

  Future<void> _moveKitToGrowOut(Litter litter, Kit kit) async {
    await _moveKitToStage(litter, kit, 'GrowOut');
  }

  Future<void> _confirmMoveKitToQuarantine(Litter litter, Kit kit) async {
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Move to Quarantine',
      content: 'Do you want to move Kit ${_getKitDisplayTag(litter, kit)} to Quarantine?',
      cancelText: 'Cancel',
      confirmText: 'Yes',
      confirmColor: kLilacDeep,
    );
    if (confirmed == true) {
      await _moveKitToStage(litter, kit, 'Quarantine');
    }
  }

  Future<void> _toggleMarkForGrowOut(Litter litter, Kit kit, bool mark) async {
    final index = litters.indexWhere((l) => l.id == litter.id);
    if (index == -1) return;

    final currentLitter = litters[index];
    final kitsList = _getOrGenerateLitterKits(currentLitter);

    final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
    bool updated = false;

    final updatedKits = kitsList.map((k) {
      final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
      final bool isExactId = k.id == kit.id;
      final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
          (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
          kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;

      if ((isExactId || isNumericMatch) && !updated) {
        updated = true;
        String newDetails = (k.details ?? '').trim();
        if (mark) {
          if (!newDetails.toLowerCase().contains('grow-out') && !newDetails.toLowerCase().contains('grow out')) {
            newDetails = newDetails.isEmpty ? 'Grow-out' : '$newDetails • Grow-out';
          }
        } else {
          final parts = newDetails
              .split('•')
              .map((p) => p.trim())
              .where((p) => !p.toLowerCase().contains('grow-out') && !p.toLowerCase().contains('grow out') && p.isNotEmpty)
              .toList();
          newDetails = parts.join(' • ');
        }
        return k.copyWith(details: newDetails.isEmpty ? null : newDetails);
      }
      return k;
    }).toList();

    final updatedLitter = currentLitter.copyWith(kits: updatedKits);
    await _db.updateLitter(updatedLitter);
    notifyDataChanged();
    await _refreshLitters();

    if (mounted) {
      final kitTag = _getKitDisplayTag(litter, kit);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            duration: const Duration(milliseconds: 800),
          content: Text(mark ? 'Kit $kitTag marked for Grow-out' : 'Grow-out cancelled for Kit $kitTag'),
          backgroundColor: appSurface(0xFF7B6BA0),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showLitterActions(Litter litter) async {
    _searchFocusNode.canRequestFocus = false;
    FocusScope.of(context).unfocus();

    final lStatus = litter.status.toLowerCase().trim();
    final bool allKitsSold = litter.kits.isNotEmpty &&
        litter.kits.every((k) =>
            k.status.toLowerCase() == 'sold' ||
            k.status.toLowerCase() == 'cull' ||
            k.status.toLowerCase() == 'butchered' ||
            k.status.toLowerCase() == 'dead' ||
            k.status.toLowerCase() == 'died');

    String effectiveStage = _currentStage.toLowerCase();
    if (effectiveStage == 'all') {
      final doe = _rabbitMap[litter.doeId];
      final int weanWeeks = doe?.customWeanWeek ?? SettingsService.instance.weanAge;
      final int weanDays = weanWeeks * 7;
      final bool isWeanPassed = (litter.weanDate != null
              ? litter.weanDate!.isBefore(DateTime.now())
              : litter.ageDays >= weanDays) ||
          lStatus == 'weaned';

      if (lStatus == 'archived' || lStatus == 'cull' || lStatus == 'died' || lStatus == 'sold' || _isLitterArchived(litter)) {
        effectiveStage = 'archive';
      } else if (lStatus == 'quarantine' || litter.kits.any((k) => k.status.toLowerCase() == 'quarantine')) {
        effectiveStage = 'quarantine';
      } else if (lStatus == 'growout' || lStatus == 'grow out' || lStatus == 'grow-out' || (litter.kits.isNotEmpty && litter.kits.every((k) => k.status.toLowerCase().contains('grow')))) {
        effectiveStage = 'growout';
      } else if (lStatus == 'weaned' || isWeanPassed || litter.kits.any((k) => k.status.toLowerCase() == 'weaned')) {
        effectiveStage = 'weaned';
      } else {
        effectiveStage = 'nursing';
      }
    }

    List<Widget> actionPills = [];

    if (effectiveStage == 'archive') {
      // Archive: Edit Birth Info, Move (Move to Weaned, Move to Grow-Out, Move to Quarantine, Move to Cage No.), Delete from Archive
      actionPills = [
        _buildLitterActionPill(
          label: 'Edit Birth Info',
          onTap: () async {
            Navigator.pop(context);
            final doe = await _db.getRabbit(litter.doeId);
            if (doe != null && mounted) {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                enableDrag: false,
                backgroundColor: Colors.transparent,
                builder: (context) => LogBirthModal(
                  doe: doe,
                  existingLitter: litter,
                  onComplete: () => _refreshLitters(),
                ),
              );
            }
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move',
          onTap: () {
            _showMoveLitterModal(litter, fromStage: 'archive', parentContext: context);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Delete from Archive',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _showDeleteFromArchiveConfirmation(litter);
          },
        ),
      ];
    } else if (effectiveStage == 'nursing') {
      // Nursing: Edit Birth Info, Foster Litter, Move (Move to Weaned, Move to Grow-Out, Move to Quarantine, Move to Cage No.), Litter Died, Cull Litter, Delete Litter
      actionPills = [
        _buildLitterActionPill(
          label: 'Edit Birth Info',
          onTap: () async {
            Navigator.pop(context);
            final doe = await _db.getRabbit(litter.doeId);
            if (doe != null && mounted) {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                enableDrag: false,
                backgroundColor: Colors.transparent,
                builder: (context) => LogBirthModal(
                  doe: doe,
                  existingLitter: litter,
                  onComplete: () => _refreshLitters(),
                ),
              );
            }
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Foster Litter',
          onTap: () {
            Navigator.pop(context);
            _showFosterKitsModal(context, litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move',
          onTap: () {
            _showMoveLitterModal(litter, fromStage: 'nursing', parentContext: context);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Litter Died',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markLitterAsDied(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Cull Litter',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markLitterAsCulled(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Delete Litter',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _showDeleteConfirmation(litter);
          },
        ),
      ];
    } else if (effectiveStage == 'weaned') {
      // Weaned: Edit Birth Info, Move (Move to Nursing, Move to Grow-Out, Move to Archive, Move to Quarantine, Move to Cage No.), Sell Litter, Litter Died, Cull Litter, Delete Litter
      actionPills = [
        _buildLitterActionPill(
          label: 'Edit Birth Info',
          onTap: () async {
            Navigator.pop(context);
            final doe = await _db.getRabbit(litter.doeId);
            if (doe != null && mounted) {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                enableDrag: false,
                backgroundColor: Colors.transparent,
                builder: (context) => LogBirthModal(
                  doe: doe,
                  existingLitter: litter,
                  onComplete: () => _refreshLitters(),
                ),
              );
            }
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move',
          onTap: () {
            _showMoveLitterModal(litter, fromStage: 'weaned', parentContext: context);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Sell Litter',
          onTap: () {
            Navigator.pop(context);
            _showSellLitterDialog(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Litter Died',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markLitterAsDied(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Cull Litter',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markLitterAsCulled(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Delete Litter',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _showDeleteConfirmation(litter);
          },
        ),
      ];
    } else if (effectiveStage == 'growout') {
      // Grow Out (ONLY THE KIT MOVES to GROW OUT. See FIGMA GoQuScreen.jpg)
      // (INDIVIDUAL KIT PROFILE, Not the whole litter)
      final growOutKits = _getOrGenerateLitterKits(litter).where((k) => _kitMatchesStage(k, litter)).toList();
      if (growOutKits.length == 1) {
        _showKitActions(litter, growOutKits.first);
        return;
      } else if (growOutKits.length > 1) {
        await showModalBottomSheet(
          context: context,
          backgroundColor: Colors.transparent,
          isScrollControlled: true,
          builder: (context) => Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.85,
            ),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: appSurface(0xFFE5E5EA),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Litter ${litter.id} - Grow Out',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF2C2C2E),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Select a kit to view profile options',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: appColor(0xFF8E8E93),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close, color: appColor(0xFF2C2C2E), size: 24),
                          onPressed: () => Navigator.pop(context),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: appSurface(0xFFEDE6F6),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        children: [
                          for (int i = 0; i < growOutKits.length; i++) ...[
                            _buildLitterActionPill(
                              label: 'Kit ${_getKitDisplayTag(litter, growOutKits[i])} - ${growOutKits[i].color} ${growOutKits[i].sex == 'M' ? '♂' : (growOutKits[i].sex == 'F' ? '♀' : '')}',
                              onTap: () {
                                Navigator.pop(context);
                                _showKitActions(litter, growOutKits[i]);
                              },
                            ),
                            if (i < growOutKits.length - 1) const SizedBox(height: 10),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        return;
      } else {
        final allKits = _getOrGenerateLitterKits(litter);
        if (allKits.isNotEmpty) {
          _showKitActions(litter, allKits.first);
          return;
        }
      }
    } else if (effectiveStage == 'quarantine') {
      actionPills = [
        _buildLitterActionPill(
          label: 'Edit Birth Info',
          onTap: () async {
            Navigator.pop(context);
            final doe = await _db.getRabbit(litter.doeId);
            if (doe != null && mounted) {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                enableDrag: false,
                backgroundColor: Colors.transparent,
                builder: (context) => LogBirthModal(
                  doe: doe,
                  existingLitter: litter,
                  onComplete: () => _refreshLitters(),
                ),
              );
            }
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move',
          onTap: () {
            _showMoveLitterModal(litter, fromStage: 'quarantine', parentContext: context);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Sell Litter',
          onTap: () {
            Navigator.pop(context);
            _showSellLitterDialog(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Litter Died',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markLitterAsDied(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Cull Litter',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markLitterAsCulled(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Delete Litter',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _showDeleteConfirmation(litter);
          },
        ),
      ];
    } else {
      actionPills = [
        _buildLitterActionPill(
          label: 'Edit Birth Info',
          onTap: () async {
            Navigator.pop(context);
            final doe = await _db.getRabbit(litter.doeId);
            if (doe != null && mounted) {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                enableDrag: false,
                backgroundColor: Colors.transparent,
                builder: (context) => LogBirthModal(
                  doe: doe,
                  existingLitter: litter,
                  onComplete: () => _refreshLitters(),
                ),
              );
            }
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Archive',
          onTap: () async {
            Navigator.pop(context);
            await _moveLitterToStage(litter, 'Archived');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Litter Died',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markLitterAsDied(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Cull Litter',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markLitterAsCulled(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Delete Litter',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _showDeleteConfirmation(litter);
          },
        ),
      ];
    }

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: true,
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top drag bar
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: appSurface(0xFFE5E5EA),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),

                // Header
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Litter ${litter.id}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF2C2C2E),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            litter.status.isNotEmpty
                                ? (litter.status[0].toUpperCase() + litter.status.substring(1))
                                : 'Nursing',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: appColor(0xFF8E8E93),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: appColor(0xFF2C2C2E), size: 24),
                      onPressed: () => Navigator.pop(context),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Soft Purple/Lilac Container holding white pill buttons
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFEDE6F6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: actionPills,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showMoveLitterModal(Litter litter, {String? fromStage, BuildContext? parentContext}) async {
    final stage = (fromStage ?? _currentStage).toLowerCase().trim();
    List<Widget> movePills = [];

    void closeModals() {
      Navigator.pop(context);
      if (parentContext != null && parentContext.mounted) {
        Navigator.of(parentContext).pop();
      }
    }

    if (stage == 'weaned') {
      // Weaned: Move to Nursing, Move to Grow-Out, Move to Archive, Move to Quarantine, Move to Cage No.
      movePills = [
        _buildLitterActionPill(
          label: 'Move to Nursing',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Nursing');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Grow-Out',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'GrowOut');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Archive',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Archived');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Quarantine',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Quarantine');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Cage No.',
          onTap: () {
            closeModals();
            _showMoveCageDialog(litter);
          },
        ),
      ];
    } else if (stage == 'archive') {
      // Archive: Move to Weaned, Move to Grow-Out, Move to Quarantine, Move to Cage No.
      movePills = [
        _buildLitterActionPill(
          label: 'Move to Weaned',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Weaned');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Grow-Out',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'GrowOut');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Quarantine',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Quarantine');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Cage No.',
          onTap: () {
            closeModals();
            _showMoveCageDialog(litter);
          },
        ),
      ];
    } else if (stage == 'quarantine') {
      // Quarantine: Move to Nursing, Move to Weaned, Move to Grow-Out, Move to Archive, Move to Cage No.
      movePills = [
        _buildLitterActionPill(
          label: 'Move to Nursing',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Nursing');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Weaned',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Weaned');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Grow-Out',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'GrowOut');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Archive',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Archived');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Cage No.',
          onTap: () {
            closeModals();
            _showMoveCageDialog(litter);
          },
        ),
      ];
    } else if (stage == 'growout' || stage == 'grow out' || stage == 'grow-out') {
      // Grow-Out: Move to Nursing, Move to Weaned, Move to Cage No., Move to Archive, Move to Quarantine
      movePills = [
        _buildLitterActionPill(
          label: 'Move to Nursing',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Nursing');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Weaned',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Weaned');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Cage No.',
          onTap: () {
            closeModals();
            _showMoveCageDialog(litter);
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Archive',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Archived');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Quarantine',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Quarantine');
          },
        ),
      ];
    } else {
      // Nursing (default): Move to Weaned, Move to Grow-Out, Move to Quarantine, Move to Cage No.
      movePills = [
        _buildLitterActionPill(
          label: 'Move to Weaned',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Weaned');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Grow-Out',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'GrowOut');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Quarantine',
          onTap: () async {
            closeModals();
            await _moveLitterToStage(litter, 'Quarantine');
          },
        ),
        const SizedBox(height: 10),
        _buildLitterActionPill(
          label: 'Move to Cage No.',
          onTap: () {
            closeModals();
            _showMoveCageDialog(litter);
          },
        ),
      ];
    }

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top drag bar
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: appSurface(0xFFE5E5EA),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),

                // Header
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        'Move Litter ${litter.id}',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: appColor(0xFF2C2C2E),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: appColor(0xFF2C2C2E), size: 24),
                      onPressed: () => Navigator.pop(context),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Soft Purple/Lilac Container holding white pill buttons
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFEDE6F6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: movePills,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showMoveKitModal(Litter litter, Kit kit) async {
    final DateTime? kitDob = litter.dob ?? litter.kindleDate;
    final int kitAgeDays = kitDob != null
        ? DateTime.now().difference(kitDob).inDays
        : litter.ageDays;
    final String kitTag = _getKitDisplayTag(litter, kit);

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top drag bar
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: appSurface(0xFFE5E5EA),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),

                // Header
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Move Kit $kitTag',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF2C2C2E),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Select destination stage, herd or cage',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: appColor(0xFF8E8E93),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: appColor(0xFF2C2C2E), size: 24),
                      onPressed: () => Navigator.pop(context),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Soft Purple/Lilac Container holding white pill buttons
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFEDE6F6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: [
                      _buildLitterActionPill(
                        label: 'Move to Herd',
                        onTap: () {
                          Navigator.pop(context);
                          final bool isUnder5Months = kitAgeDays < 150;
                          _promoteKitToMature(litter, kit, isGrowOut: isUnder5Months);
                        },
                      ),
                      const SizedBox(height: 10),
                      _buildLitterActionPill(
                        label: 'Move to Nursing',
                        onTap: () async {
                          Navigator.pop(context);
                          await _moveKitToStage(litter, kit, 'Nursing');
                        },
                      ),
                      const SizedBox(height: 10),
                      _buildLitterActionPill(
                        label: 'Move to Weaned',
                        onTap: () async {
                          Navigator.pop(context);
                          await _moveKitToStage(litter, kit, 'Weaned');
                        },
                      ),
                      const SizedBox(height: 10),
                      _buildLitterActionPill(
                        label: 'Move to Cage No.',
                        onTap: () {
                          Navigator.pop(context);
                          _showMoveCageDialog(litter);
                        },
                      ),
                      const SizedBox(height: 10),
                      _buildLitterActionPill(
                        label: 'Move to Archive',
                        onTap: () async {
                          Navigator.pop(context);
                          await _moveKitToStage(litter, kit, 'Archived');
                        },
                      ),
                      const SizedBox(height: 10),
                      _buildLitterActionPill(
                        label: 'Move to Quarantine',
                        onTap: () async {
                          Navigator.pop(context);
                          await _moveKitToStage(litter, kit, 'Quarantine');
                        },
                      ),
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

  Future<void> _moveLitterToStage(Litter litter, String targetStage) async {
    try {
      final index = litters.indexWhere((l) => l.id == litter.id);
      if (index == -1) return;

      final currentLitter = litters[index];
      final int weanDays = SettingsService.instance.weanAge * 7;
      final kitsList = _getOrGenerateLitterKits(currentLitter);

      List<Kit> updatedKits = kitsList.map<Kit>((k) {
        final st = k.status.toLowerCase().trim();
        final bool isTerminalOutcome = st == 'dead' ||
            st == 'died' ||
            st == 'deceased' ||
            st == 'sold' ||
            st == 'butchered' ||
            st == 'cull' ||
            st == 'culled';
        final bool isIndependentStatus = st == 'growout' ||
            st == 'grow out' ||
            st == 'grow-out' ||
            st == 'quarantine' ||
            st == 'promoted' ||
            st == 'herd' ||
            st == 'added to herd';
        if (!isTerminalOutcome && !isIndependentStatus) {
          return k.copyWith(
            status: targetStage == 'Archived' ? 'Archived' : targetStage,
          );
        }
        return k;
      }).toList();

      int aliveCount = updatedKits.where((k) {
        final s = k.status.toLowerCase().trim();
        return s != 'dead' && s != 'died' && s != 'deceased' && s != 'cull' && s != 'culled' && s != 'sold' && s != 'butchered';
      }).length;

      // If moving out of Archive (e.g. to Nursing, Weaned, GrowOut, Quarantine) and all kits were marked terminal (cull/died),
      // revive non-sold/non-butchered kits to targetStage so the litter has active kits!
      if (aliveCount == 0 && targetStage != 'Archived') {
        updatedKits = kitsList.map<Kit>((k) {
          final st = k.status.toLowerCase().trim();
          final bool isIndependentStatus = st == 'growout' ||
              st == 'grow out' ||
              st == 'grow-out' ||
              st == 'quarantine' ||
              st == 'promoted' ||
              st == 'herd' ||
              st == 'added to herd';
          if (st != 'sold' && st != 'butchered' && !isIndependentStatus) {
            return k.copyWith(status: targetStage);
          }
          return k;
        }).toList();

        aliveCount = updatedKits.where((k) {
          final s = k.status.toLowerCase().trim();
          return s != 'dead' && s != 'died' && s != 'deceased' && s != 'cull' && s != 'culled' && s != 'sold' && s != 'butchered';
        }).length;
      }

      final birthDate = currentLitter.dob ?? currentLitter.kindleDate;
      final DateTime? updatedWeanDate = targetStage == 'Weaned'
          ? (currentLitter.weanDate ?? DateTime.now())
          : (targetStage == 'Nursing'
              ? (birthDate != null ? birthDate.add(Duration(days: weanDays)) : DateTime.now().add(Duration(days: weanDays)))
              : currentLitter.weanDate);

      final updatedLitter = currentLitter.copyWith(
        status: targetStage,
        kits: updatedKits,
        weanDate: updatedWeanDate,
        missedLitter: targetStage == 'Archived' ? currentLitter.missedLitter : false,
        aliveKits: aliveCount > 0 ? aliveCount : currentLitter.aliveKits,
        totalKits: (currentLitter.totalKits != null && currentLitter.totalKits! > 0)
            ? currentLitter.totalKits
            : (aliveCount > 0 ? aliveCount : currentLitter.totalKits),
      );

      if (targetStage == 'Nursing' && litter.doeId.isNotEmpty) {
        await _db.restoreDoeNursingStatus(litter.doeId, updatedLitter.copyWith(aliveKits: aliveCount));
      }

      await _db.updateLitter(updatedLitter);

      if (targetStage == 'Weaned' || targetStage == 'GrowOut' || targetStage == 'Archived') {
        await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
      }

      notifyDataChanged();
      await _refreshLitters();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('Litter ${litter.id} moved to $targetStage'),
            backgroundColor: appSurface(0xFF7B6BA0),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('Error moving litter: $e'),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Widget _buildLitterActionPill({
    required String label,
    required VoidCallback onTap,
    bool isDestructive = false,
    String? subtitle,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.circular(24),
          border: isDestructive ? Border.all(color: appSurface(0xFFFFCDD2), width: 1) : null,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.02),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              textAlign: TextAlign.left,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: isDestructive ? appColor(0xFFE53935) : appColor(0xFF2C2C2E),
              ),
            ),
            if (subtitle != null && subtitle.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: appColor(0xFF8E8E93),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showDeleteFromArchiveConfirmation(Litter litter) async {
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Delete from Archive?',
      content:
          'Litter ${litter.id} will be removed from the Archive tab in Nursery Manager, but will remain saved under Litter History.',
      cancelText: 'Cancel',
      confirmText: 'Delete from Archive',
      isDestructive: true,
    );

    if (confirmed == true) {
      try {
        final db = await _db.database;
        await db.update(
          'litters',
          {
            'status': 'history_only',
            'updatedAt': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [litter.id],
        );
        await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
        await _refreshLitters();
        if (mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Litter ${litter.id} deleted from Archive (saved under Litter History)'),
              backgroundColor: appSurface(0xFF7B6BA0),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Error: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  void _markLitterAsDied(Litter litter) async {
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Mark Litter as Died',
      content:
          'Are you sure you want to mark all kits in Litter ${litter.id} as died? This will reset the doe to Open.',
      cancelText: 'Cancel',
      confirmText: 'Confirm',
      isDestructive: true,
    );

    if (confirmed == true) {
      try {
        final updatedKits = litter.kits.map((k) {
          if (!k.isArchived && k.status.toLowerCase() != 'sold' && k.status.toLowerCase() != 'butchered') {
            return k.copyWith(status: 'Died');
          }
          return k;
        }).toList();

        final updatedLitter = litter.copyWith(
          kits: updatedKits,
          status: 'Died',
          aliveKits: 0,
          deadKits: (litter.deadKits ?? 0) + (litter.aliveKits ?? litter.kits.length),
        );

        await _db.updateLitter(updatedLitter);
        await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
        await _refreshLitters();

        if (mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
            duration: const Duration(milliseconds: 800),
              content: Text('Litter ${litter.id} marked as died'),
              backgroundColor: appSurface(0xFF7B6BA0),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Error: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  void _markLitterAsCulled(Litter litter) async {
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Cull Litter',
      content:
          'Are you sure you want to cull Litter ${litter.id}? This will mark all kits in the litter as culled and reset the doe to Open.',
      cancelText: 'Cancel',
      confirmText: 'Confirm',
      isDestructive: true,
    );

    if (confirmed == true) {
      try {
        final updatedKits = litter.kits.map((k) {
          if (!k.isArchived && k.status.toLowerCase() != 'sold' && k.status.toLowerCase() != 'butchered') {
            return k.copyWith(status: 'Cull');
          }
          return k;
        }).toList();

        final updatedLitter = litter.copyWith(
          kits: updatedKits,
          status: 'Cull',
          aliveKits: 0,
          deadKits: (litter.deadKits ?? 0) + (litter.aliveKits ?? litter.kits.length),
        );

        await _db.updateLitter(updatedLitter);
        await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
        await _refreshLitters();

        if (mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
            duration: const Duration(milliseconds: 800),
              content: Text('Litter ${litter.id} marked as culled'),
              backgroundColor: appSurface(0xFF7B6BA0),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Error: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  String _getKitDisplayTag(Litter litter, Kit kit) {
    final bool isFosteredIn = kit.id.startsWith('F-') ||
        kit.id.startsWith('foster_') ||
        (kit.details != null && kit.details!.toLowerCase().contains('fostered from'));

    if (isFosteredIn) {
      if (kit.id.startsWith('F-')) return kit.id;
      final fosteredKits = litter.kits.where((k) =>
        k.id.startsWith('F-') ||
        k.id.startsWith('foster_') ||
        (k.details != null && k.details!.toLowerCase().contains('fostered from'))
      ).toList();
      final idx = fosteredKits.indexOf(kit) + 1;
      return 'F-${idx > 0 ? idx : 1}';
    } else {
      final numericPart = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
      final idx = (numericPart.isNotEmpty && numericPart.length <= 4)
          ? numericPart
          : (litter.kits.indexOf(kit) + 1).toString();
      return 'K-$idx';
    }
  }

  Future<void> _showKitActions(Litter litter, Kit kit) async {
    _searchFocusNode.canRequestFocus = false;
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();

    final DateTime? kitDob = litter.dob ?? litter.kindleDate;
    final int kitAgeDays = kitDob != null
        ? DateTime.now().difference(kitDob).inDays
        : litter.ageDays;
    final int weanDays = SettingsService.instance.weanAge * 7;
    final bool isWeanAgeReached = kitAgeDays >= weanDays;

    final String kStatus = kit.status.toLowerCase().trim();
    final String lStatus = litter.status.toLowerCase().trim();

    final currentStageLower = _currentStage.toLowerCase().trim();
    String kitStage = 'nursing';
    final bool isKitExplicitGrowOut = kStatus == 'growout' || kStatus == 'grow out' || kStatus == 'grow-out';
    final bool isKitExplicitQuarantine = kStatus == 'quarantine';

    if (isKitExplicitGrowOut) {
      kitStage = 'growout';
    } else if (isKitExplicitQuarantine) {
      kitStage = 'quarantine';
    } else if (currentStageLower == 'nursing') {
      kitStage = 'nursing';
    } else if (currentStageLower == 'weaned') {
      kitStage = 'weaned';
    } else if (currentStageLower == 'quarantine') {
      kitStage = 'quarantine';
    } else if (currentStageLower == 'archive') {
      kitStage = 'archive';
    } else if (currentStageLower == 'growout' || currentStageLower == 'grow out' || currentStageLower == 'grow-out') {
      kitStage = 'growout';
    } else if (kStatus == 'weaned' || (kStatus.isEmpty && (lStatus == 'weaned' || (litter.weanDate != null && DateTime.now().isAfter(litter.weanDate!)) || isWeanAgeReached))) {
      kitStage = 'weaned';
    } else if (lStatus == 'archived' || kStatus == 'archived') {
      kitStage = 'archive';
    } else if (kStatus == 'sold' || kStatus == 'dead' || kStatus == 'died') {
      // Determine stage for sold/dead kit based on age and litter status
      if (lStatus == 'quarantine') {
        kitStage = 'quarantine';
      } else if (lStatus == 'growout' || lStatus == 'grow out' || lStatus == 'grow-out') {
        kitStage = 'growout';
      } else if (lStatus == 'weaned' || isWeanAgeReached) {
        kitStage = 'weaned';
      } else {
        kitStage = 'nursing';
      }
    } else {
      kitStage = 'nursing';
    }

    final bool isFosteredIn = kit.id.startsWith('F-') ||
        kit.id.startsWith('foster_') ||
        (kit.details != null && kit.details!.toLowerCase().contains('fostered from'));
    final bool isFosteredOut = kit.status.toLowerCase() == 'fostered' ||
        (kit.details != null && kit.details!.toLowerCase().contains('fostered to'));
    final bool isFostered = isFosteredIn || isFosteredOut;

    final bool isSold = kStatus == 'sold';
    final bool isDeadOrCulled = kStatus == 'dead' ||
        kStatus == 'died' ||
        kStatus == 'deceased' ||
        kStatus == 'cull' ||
        kStatus == 'culled';

    final bool isReserved = kStatus == 'reserved' ||
        (kit.details != null && kit.details!.toLowerCase().contains('reserved:'));

    final String kitTag = _getKitDisplayTag(litter, kit);
    final List<Widget> actions = [];
    final bool isPeanut = _isPeanutKit(litter, kit);

    if (isPeanut && !isDeadOrCulled) {
      actions.add(_buildLitterActionPill(
        label: 'Not Peanut',
        onTap: () {
          Navigator.pop(context);
          _markKitNotPeanut(litter, kit);
        },
      ));
      actions.add(_buildLitterActionPill(
        label: 'Cull',
        onTap: () {
          Navigator.pop(context);
          _markKitAsCulled(litter, kit);
        },
      ));
      actions.add(_buildLitterActionPill(
        label: 'Died',
        onTap: () {
          Navigator.pop(context);
          _markKitAsDied(litter, kit);
        },
      ));
    } else if (kitStage == 'nursing') {
      // Nursing
      // 1. Edit Kit Info
      actions.add(_buildLitterActionPill(
        label: 'Edit Kit Info',
        onTap: () {
          Navigator.pop(context);
          _showEditKitDetails(litter, kit);
        },
      ));

      // 2. Foster Kit
      if (isFostered) {
        actions.add(_buildLitterActionPill(
          label: 'Cancel Foster',
          onTap: () {
            Navigator.pop(context);
            _cancelFosterKit(litter, kit);
          },
        ));
      } else {
        actions.add(_buildLitterActionPill(
          label: 'Foster Kit',
          onTap: () {
            Navigator.pop(context);
            _showFosterKitDialog(litter, kit);
          },
        ));
      }

      // 3. Record Health
      actions.add(_buildLitterActionPill(
        label: 'Record Health',
        onTap: () {
          Navigator.pop(context);
          _showKitHealthRecord(litter, kit);
        },
      ));

      // 4. Log Weight
      actions.add(_buildLitterActionPill(
        label: 'Log Weight',
        onTap: () {
          Navigator.pop(context);
          _logKitWeight(litter, kit);
        },
      ));

      // 5. Mark for Grow Out / Cancel Grow out
      final bool isMarkedForGrowOut = kit.details != null &&
          (kit.details!.toLowerCase().contains('grow-out') || kit.details!.toLowerCase().contains('grow out'));
      if (isMarkedForGrowOut) {
        actions.add(_buildLitterActionPill(
          label: 'Cancel Grow out',
          onTap: () {
            Navigator.pop(context);
            _toggleMarkForGrowOut(litter, kit, false);
          },
        ));
      } else {
        actions.add(_buildLitterActionPill(
          label: 'Mark for Grow-Out',
          onTap: () {
            Navigator.pop(context);
            _toggleMarkForGrowOut(litter, kit, true);
          },
        ));
      }

      // 6. Reserve Kit
      if (isReserved) {
        actions.add(_buildLitterActionPill(
          label: 'Cancel Reservation',
          onTap: () {
            _searchFocusNode.canRequestFocus = false;
            FocusManager.instance.primaryFocus?.unfocus();
            Navigator.pop(context);
            _cancelKitReservation(litter, kit);
          },
        ));
      } else {
        actions.add(_buildLitterActionPill(
          label: 'Reserve Kit',
          onTap: () {
            Navigator.pop(context);
            _showReserveKitDialog(litter, kit);
          },
        ));
      }

      // 7. Birth Certificate
      actions.add(_buildLitterActionPill(
        label: 'Birth Certificate',
        onTap: () {
          Navigator.pop(context);
          _showKitBirthCertificate(litter, kit);
        },
      ));

      // 8. Pedigree
      actions.add(_buildLitterActionPill(
        label: 'Pedigree',
        onTap: () {
          Navigator.pop(context);
          _showKitPedigree(litter, kit);
        },
      ));

      // 9. Kit Died / Bring Back to Life
      if (isDeadOrCulled) {
        actions.add(_buildLitterActionPill(
          label: 'Bring Back to Life',
          onTap: () {
            Navigator.pop(context);
            _showReverseKitDiedDialog(litter, kit);
          },
        ));
      } else {
        actions.add(_buildLitterActionPill(
          label: 'Kit Died',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markKitAsDied(litter, kit);
          },
        ));

        // 10. Cull Kit
        actions.add(_buildLitterActionPill(
          label: 'Cull Kit',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markKitAsCulled(litter, kit);
          },
        ));
      }

      // 11. Delete Kit
      actions.add(_buildLitterActionPill(
        label: 'Delete Kit',
        isDestructive: true,
        onTap: () {
          Navigator.pop(context);
          _showDeleteKitConfirm(litter, kit);
        },
      ));
    } else if (kitStage == 'weaned') {
      // Weaned
      if (isSold) {
        // 1. Edit Kit Info
        actions.add(_buildLitterActionPill(
          label: 'Edit Kit Info',
          onTap: () {
            Navigator.pop(context);
            _showEditKitDetails(litter, kit);
          },
        ));

        // 2. Cancel Sale
        actions.add(_buildLitterActionPill(
          label: 'Cancel Sale',
          onTap: () {
            Navigator.pop(context);
            _cancelKitSale(litter, kit);
          },
        ));

        // 3. Birth Certificate
        actions.add(_buildLitterActionPill(
          label: 'Birth Certificate',
          onTap: () {
            Navigator.pop(context);
            _showKitBirthCertificate(litter, kit);
          },
        ));

        // 4. Pedigree
        actions.add(_buildLitterActionPill(
          label: 'Pedigree',
          onTap: () {
            Navigator.pop(context);
            _showKitPedigree(litter, kit);
          },
        ));
      } else if (isReserved) {
        // 1. Edit Kit Info
        actions.add(_buildLitterActionPill(
          label: 'Edit Kit Info',
          onTap: () {
            Navigator.pop(context);
            _showEditKitDetails(litter, kit);
          },
        ));

        // 2. Cancel Reservation
        actions.add(_buildLitterActionPill(
          label: 'Cancel Reservation',
          onTap: () {
            _searchFocusNode.canRequestFocus = false;
            FocusManager.instance.primaryFocus?.unfocus();
            Navigator.pop(context);
            _cancelKitReservation(litter, kit);
          },
        ));

        // 3. Complete Sale
        actions.add(_buildLitterActionPill(
          label: 'Complete Sale',
          onTap: () {
            Navigator.pop(context);
            _showSellKitDialog(litter, kit);
          },
        ));

        // 4. Birth Certificate
        actions.add(_buildLitterActionPill(
          label: 'Birth Certificate',
          onTap: () {
            Navigator.pop(context);
            _showKitBirthCertificate(litter, kit);
          },
        ));

        // 5. Pedigree
        actions.add(_buildLitterActionPill(
          label: 'Pedigree',
          onTap: () {
            Navigator.pop(context);
            _showKitPedigree(litter, kit);
          },
        ));
      } else {
        // Standard unreserved Weaned Kit
        // 1. Edit Kit Info
        actions.add(_buildLitterActionPill(
          label: 'Edit Kit Info',
          onTap: () {
            Navigator.pop(context);
            _showEditKitDetails(litter, kit);
          },
        ));

        // 2. Sell Kit
        actions.add(_buildLitterActionPill(
          label: 'Sell Kit',
          onTap: () {
            Navigator.pop(context);
            _showSellKitDialog(litter, kit);
          },
        ));

        // 3. Reserve Kit
        actions.add(_buildLitterActionPill(
          label: 'Reserve Kit',
          onTap: () {
            Navigator.pop(context);
            _showReserveKitDialog(litter, kit);
          },
        ));

        // 4. Record Health
        actions.add(_buildLitterActionPill(
          label: 'Record Health',
          onTap: () {
            Navigator.pop(context);
            _showKitHealthRecord(litter, kit);
          },
        ));

        // 5. Log Weight
        actions.add(_buildLitterActionPill(
          label: 'Log Weight',
          onTap: () {
            Navigator.pop(context);
            _logKitWeight(litter, kit);
          },
        ));

        // 6. Move to Grow Out
        actions.add(_buildLitterActionPill(
          label: 'Move to Grow Out',
          onTap: () {
            Navigator.pop(context);
            _moveKitToStage(litter, kit, 'GrowOut');
          },
        ));

        // 7. Birth Certificate
        actions.add(_buildLitterActionPill(
          label: 'Birth Certificate',
          onTap: () {
            Navigator.pop(context);
            _showKitBirthCertificate(litter, kit);
          },
        ));

        // 8. Pedigree
        actions.add(_buildLitterActionPill(
          label: 'Pedigree',
          onTap: () {
            Navigator.pop(context);
            _showKitPedigree(litter, kit);
          },
        ));

        // 9. Quarantine
        actions.add(_buildLitterActionPill(
          label: 'Quarantine',
          onTap: () {
            Navigator.pop(context);
            _confirmMoveKitToQuarantine(litter, kit);
          },
        ));

        // 10. Kit Died / Bring Back to Life
        if (isDeadOrCulled) {
          actions.add(_buildLitterActionPill(
            label: 'Bring Back to Life',
            onTap: () {
              Navigator.pop(context);
              _showReverseKitDiedDialog(litter, kit);
            },
          ));
        } else {
          actions.add(_buildLitterActionPill(
            label: 'Kit Died',
            isDestructive: true,
            onTap: () {
              Navigator.pop(context);
              _markKitAsDied(litter, kit);
            },
          ));

          // 11. Cull Kit
          actions.add(_buildLitterActionPill(
            label: 'Cull Kit',
            isDestructive: true,
            onTap: () {
              Navigator.pop(context);
              _markKitAsCulled(litter, kit);
            },
          ));
        }

        // 12. Delete Kit
        actions.add(_buildLitterActionPill(
          label: 'Delete Kit',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _showDeleteKitConfirm(litter, kit);
          },
        ));
      }
    } else if (kitStage == 'growout') {
      // Grow-Out
      // 1. View Profile
      actions.add(_buildLitterActionPill(
        label: 'View Profile',
        onTap: () {
          Navigator.pop(context);
          _openKitProfile(litter, kit);
        },
      ));

      // 2. Edit Kit Info
      actions.add(_buildLitterActionPill(
        label: 'Edit Kit Info',
        onTap: () {
          Navigator.pop(context);
          _showEditKitDetails(litter, kit);
        },
      ));

      // 3. Move to Herd
      actions.add(_buildLitterActionPill(
        label: 'Move to Herd',
        onTap: () {
          Navigator.pop(context);
          final bool isUnder5Months = kitAgeDays < 150;
          _promoteKitToMature(litter, kit, isGrowOut: isUnder5Months);
        },
      ));

      // 4. Move to Weaned
      actions.add(_buildLitterActionPill(
        label: 'Move to Weaned',
        onTap: () {
          Navigator.pop(context);
          _moveKitToStage(litter, kit, 'Weaned');
        },
      ));

      // 5. Move to Cage No.
      actions.add(_buildLitterActionPill(
        label: 'Move to Cage No.',
        onTap: () {
          Navigator.pop(context);
          _showMoveCageDialog(litter);
        },
      ));

      // 6. Record Health
      actions.add(_buildLitterActionPill(
        label: 'Record Health',
        onTap: () {
          Navigator.pop(context);
          _showKitHealthRecord(litter, kit);
        },
      ));

      // 7. Log Weight
      actions.add(_buildLitterActionPill(
        label: 'Log Weight',
        onTap: () {
          Navigator.pop(context);
          _logKitWeight(litter, kit);
        },
      ));

      // 8. Birth Certificate
      actions.add(_buildLitterActionPill(
        label: 'Birth Certificate',
        onTap: () {
          Navigator.pop(context);
          _showKitBirthCertificate(litter, kit);
        },
      ));

      // 9. Pedigree
      actions.add(_buildLitterActionPill(
        label: 'Pedigree',
        onTap: () {
          Navigator.pop(context);
          _showKitPedigree(litter, kit);
        },
      ));

      // 10. Quarantine
      actions.add(_buildLitterActionPill(
        label: 'Quarantine',
        onTap: () {
          Navigator.pop(context);
          _confirmMoveKitToQuarantine(litter, kit);
        },
      ));

      // 11. Kit Died / Bring Back to Life
      if (isDeadOrCulled) {
        actions.add(_buildLitterActionPill(
          label: 'Bring Back to Life',
          onTap: () {
            Navigator.pop(context);
            _showReverseKitDiedDialog(litter, kit);
          },
        ));
      } else {
        actions.add(_buildLitterActionPill(
          label: 'Kit Died',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markKitAsDied(litter, kit);
          },
        ));

        // 12. Cull Kit
        actions.add(_buildLitterActionPill(
          label: 'Cull Kit',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markKitAsCulled(litter, kit);
          },
        ));
      }

      // 13. Delete Kit
      actions.add(_buildLitterActionPill(
        label: 'Delete Kit',
        isDestructive: true,
        onTap: () {
          Navigator.pop(context);
          _showDeleteKitConfirm(litter, kit);
        },
      ));
    } else if (kitStage == 'quarantine') {
      // Quarantine
      // 1. Edit Kit Info
      actions.add(_buildLitterActionPill(
        label: 'Edit Kit Info',
        onTap: () {
          Navigator.pop(context);
          _showEditKitDetails(litter, kit);
        },
      ));

      // 2. Move to Weaned
      actions.add(_buildLitterActionPill(
        label: 'Move to Weaned',
        onTap: () {
          Navigator.pop(context);
          _moveKitToStage(litter, kit, 'Weaned');
        },
      ));

      // 3. Move to Grow Out
      actions.add(_buildLitterActionPill(
        label: 'Move to Grow Out',
        onTap: () {
          Navigator.pop(context);
          _moveKitToStage(litter, kit, 'GrowOut');
        },
      ));

      // 4. Record Health
      actions.add(_buildLitterActionPill(
        label: 'Record Health',
        onTap: () {
          Navigator.pop(context);
          _showKitHealthRecord(litter, kit);
        },
      ));

      // 5. Log Weight
      actions.add(_buildLitterActionPill(
        label: 'Log Weight',
        onTap: () {
          Navigator.pop(context);
          _logKitWeight(litter, kit);
        },
      ));

      // 6. Birth Certificate
      actions.add(_buildLitterActionPill(
        label: 'Birth Certificate',
        onTap: () {
          Navigator.pop(context);
          _showKitBirthCertificate(litter, kit);
        },
      ));

      // 7. Pedigree
      actions.add(_buildLitterActionPill(
        label: 'Pedigree',
        onTap: () {
          Navigator.pop(context);
          _showKitPedigree(litter, kit);
        },
      ));

      // 8. Move to Cage No.
      actions.add(_buildLitterActionPill(
        label: 'Move to Cage No.',
        onTap: () {
          Navigator.pop(context);
          _showMoveCageDialog(litter);
        },
      ));

      // 9. Kit Died / Bring Back to Life
      if (isDeadOrCulled) {
        actions.add(_buildLitterActionPill(
          label: 'Bring Back to Life',
          onTap: () {
            Navigator.pop(context);
            _showReverseKitDiedDialog(litter, kit);
          },
        ));
      } else {
        actions.add(_buildLitterActionPill(
          label: 'Kit Died',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markKitAsDied(litter, kit);
          },
        ));

        // 10. Cull Kit
        actions.add(_buildLitterActionPill(
          label: 'Cull Kit',
          isDestructive: true,
          onTap: () {
            Navigator.pop(context);
            _markKitAsCulled(litter, kit);
          },
        ));
      }

      // 11. Delete Kit
      actions.add(_buildLitterActionPill(
        label: 'Delete Kit',
        isDestructive: true,
        onTap: () {
          Navigator.pop(context);
          _showDeleteKitConfirm(litter, kit);
        },
      ));
    } else if (kitStage == 'archive') {
      // Archive
      // 1. Edit Kit Info
      actions.add(_buildLitterActionPill(
        label: 'Edit Kit Info',
        onTap: () {
          Navigator.pop(context);
          _showEditKitDetails(litter, kit);
        },
      ));

      // 2. If marked SOLD -> Cancel sale
      if (isSold) {
        actions.add(_buildLitterActionPill(
          label: 'Cancel Sale',
          onTap: () {
            Navigator.pop(context);
            _cancelKitSale(litter, kit);
          },
        ));
      }

      // 3. If marked Died / Culled -> Bring back to life
      if (isDeadOrCulled) {
        actions.add(_buildLitterActionPill(
          label: 'Bring Back to Life',
          onTap: () {
            Navigator.pop(context);
            _showReverseKitDiedDialog(litter, kit);
          },
        ));
      }

      // 4. Birth Certificate
      actions.add(_buildLitterActionPill(
        label: 'Birth Certificate',
        onTap: () {
          Navigator.pop(context);
          _showKitBirthCertificate(litter, kit);
        },
      ));

      // 5. Pedigree
      actions.add(_buildLitterActionPill(
        label: 'Pedigree',
        onTap: () {
          Navigator.pop(context);
          _showKitPedigree(litter, kit);
        },
      ));

      // 6. Delete Kit
      actions.add(_buildLitterActionPill(
        label: 'Delete Kit',
        isDestructive: true,
        onTap: () {
          Navigator.pop(context);
          _showDeleteKitConfirm(litter, kit);
        },
      ));
    }

    String displayStageName;
    if (kitStage == 'growout') {
      displayStageName = 'Grow Out';
    } else if (isSold) {
      displayStageName = 'Sold';
    } else if (kStatus == 'cull' || kStatus == 'culled') {
      displayStageName = 'Culled';
    } else if (kStatus == 'dead' || kStatus == 'died' || kStatus == 'deceased') {
      displayStageName = 'Died';
    } else if (kitStage == 'archive') {
      displayStageName = 'Archive';
    } else {
      displayStageName = kitStage.isNotEmpty
          ? (kitStage[0].toUpperCase() + kitStage.substring(1))
          : 'Nursing';
    }

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top drag bar
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: appSurface(0xFFE5E5EA),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Kit $kitTag',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF2C2C2E),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            displayStageName,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: appColor(0xFF8E8E93),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: appColor(0xFF2C2C2E), size: 24),
                      onPressed: () {
                        _searchFocusNode.canRequestFocus = false;
                        FocusManager.instance.primaryFocus?.unfocus();
                        Navigator.pop(context);
                      },
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFEDE6F6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: [
                      for (int i = 0; i < actions.length; i++) ...[
                        actions[i],
                        if (i < actions.length - 1) const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    _searchFocusNode.canRequestFocus = false;
    FocusManager.instance.primaryFocus?.unfocus();
  }

  Future<void> _moveKitToStage(Litter litter, Kit kit, String targetStage) async {
    try {
      final index = litters.indexWhere((l) => l.id == litter.id);
      if (index == -1) return;

      final currentLitter = litters[index];
      final kitsList = _getOrGenerateLitterKits(currentLitter);

      final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
      bool updated = false;
      final updatedKits = kitsList.map((k) {
        final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
        final bool isExactId = k.id == kit.id;
        final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
            (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
            kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
        if ((isExactId || isNumericMatch) && !updated) {
          updated = true;
          return k.copyWith(status: targetStage == 'Archived' ? 'Archived' : targetStage);
        }
        return k;
      }).toList();

      final allKitsInTargetOrOutcome = updatedKits.every((k) =>
          k.status.toLowerCase() == targetStage.toLowerCase() ||
          k.status.toLowerCase() == 'sold' ||
          k.status.toLowerCase() == 'dead' ||
          k.status.toLowerCase() == 'died' ||
          k.status.toLowerCase() == 'butchered' ||
          k.status.toLowerCase() == 'cull' ||
          k.status.toLowerCase() == 'culled');

      final bool hasAnyNursing = updatedKits.any((k) {
        final s = k.status.toLowerCase().trim();
        return s == 'nursing' || s == 'fostered';
      });

      final int weanDays = SettingsService.instance.weanAge * 7;
      final birthDate = litters[index].dob ?? litters[index].kindleDate;
      final DateTime? updatedWeanDate = targetStage == 'Weaned'
          ? (litters[index].weanDate ?? DateTime.now())
          : (targetStage == 'Nursing'
              ? (birthDate != null ? birthDate.add(Duration(days: weanDays)) : DateTime.now().add(Duration(days: weanDays)))
              : litters[index].weanDate);

      final bool hasActiveNestKit = updatedKits.any((k) {
        final st = k.status.toLowerCase().trim();
        final details = (k.details ?? '').toLowerCase();
        final bool isTerminal = st == 'dead' ||
            st == 'died' ||
            st == 'deceased' ||
            st == 'sold' ||
            st == 'butchered' ||
            st == 'cull' ||
            st == 'culled';
        final bool isIndependent = st.contains('grow') ||
            st == 'promoted' ||
            st == 'herd' ||
            st == 'added to herd' ||
            details.contains('grow-out') ||
            details.contains('grow out');
        final bool isFosteredOut = st == 'fostered' || details.contains('fostered to');
        return !k.isArchived && !isTerminal && !isIndependent && !isFosteredOut;
      });

      String newLitterStatus;
      if (!hasActiveNestKit) {
        newLitterStatus = 'archived';
      } else if (allKitsInTargetOrOutcome) {
        newLitterStatus = targetStage;
      } else if (hasAnyNursing) {
        newLitterStatus = 'Nursing';
      } else {
        newLitterStatus = targetStage;
      }

      final updatedLitter = litters[index].copyWith(
        kits: updatedKits,
        status: newLitterStatus,
        weanDate: updatedWeanDate,
      );

      if (targetStage == 'Nursing' && litter.doeId.isNotEmpty) {
        final aliveNursing = updatedKits.where((k) => !k.isArchived && k.status != 'Dead' && k.status != 'Died').length;
        await _db.restoreDoeNursingStatus(litter.doeId, updatedLitter.copyWith(aliveKits: aliveNursing));
      }

      await _db.updateLitter(updatedLitter);
      if (targetStage == 'Weaned' || targetStage == 'GrowOut' || targetStage == 'Archived') {
        await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
      }

      notifyDataChanged();
      await _refreshLitters();

      if (mounted) {
        final displayStage = targetStage == 'GrowOut' ? 'Grow out' : targetStage;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Kit ${_getKitDisplayTag(litter, kit)} moved to $displayStage'),
            backgroundColor: appSurface(0xFF7B6BA0),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('Error moving kit: $e'),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showKitBirthCertificate(Litter litter, Kit kit) {
    final String rabbitName = (kit.name != null && kit.name!.trim().isNotEmpty)
        ? kit.name!.trim()
        : (kit.id.startsWith('K-') || kit.id.startsWith('F-') ? 'Kit ${kit.id}' : kit.id);

    final kitRabbit = Rabbit(
      id: kit.id,
      name: rabbitName,
      breed: litter.breed,
      type: kit.sex == 'M' ? RabbitType.buck : RabbitType.doe,
      color: kit.color,
      dateOfBirth: litter.dob ?? litter.kindleDate,
      weight: kit.weight > 0 ? kit.weight : null,
      sireId: litter.buckId,
      damId: litter.doeId,
      status: RabbitStatus.open,
      photos: (kit.imagePath != null && kit.imagePath!.trim().isNotEmpty) ? [kit.imagePath!.trim()] : null,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.9,
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: appSurface(0xFFE9E9E7))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Birth Certificate Preview',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: appColor(0xFF2C2C2E)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 22),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: CertificateCard(rabbit: kitRabbit),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showKitPedigree(Litter litter, Kit kit) {
    final String rabbitName = (kit.name != null && kit.name!.trim().isNotEmpty)
        ? kit.name!.trim()
        : (kit.id.startsWith('K-') || kit.id.startsWith('F-') ? 'Kit ${kit.id}' : kit.id);

    final kitRabbit = Rabbit(
      id: kit.id,
      name: rabbitName,
      breed: litter.breed,
      type: kit.sex == 'M' ? RabbitType.buck : RabbitType.doe,
      color: kit.color,
      dateOfBirth: litter.dob ?? litter.kindleDate,
      weight: kit.weight > 0 ? kit.weight : null,
      sireId: litter.buckId,
      damId: litter.doeId,
      status: RabbitStatus.open,
      photos: (kit.imagePath != null && kit.imagePath!.trim().isNotEmpty) ? [kit.imagePath!.trim()] : null,
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PedigreeScreen(
          rabbitId: kitRabbit.id,
          initialRabbit: kitRabbit,
        ),
      ),
    );
  }

  void _openKitProfile(Litter litter, Kit kit) {
    final String rabbitName = (kit.name != null && kit.name!.trim().isNotEmpty)
        ? kit.name!.trim()
        : (kit.id.startsWith('K-') || kit.id.startsWith('F-') ? 'Kit ${kit.id}' : kit.id);

    final kitRabbit = Rabbit(
      id: kit.id,
      name: rabbitName,
      breed: litter.breed,
      type: kit.sex == 'M' ? RabbitType.buck : RabbitType.doe,
      color: kit.color,
      dateOfBirth: litter.dob ?? litter.kindleDate,
      weight: kit.weight > 0 ? kit.weight : null,
      sireId: litter.buckId,
      damId: litter.doeId,
      status: (kit.status.toLowerCase() == 'sold' ||
              kit.status.toLowerCase() == 'dead' ||
              kit.status.toLowerCase() == 'died' ||
              kit.status.toLowerCase() == 'culled')
          ? RabbitStatus.archived
          : RabbitStatus.active,
      archiveReason: kit.status.toLowerCase() == 'sold'
          ? ArchiveReason.sold
          : (kit.status.toLowerCase() == 'culled'
              ? ArchiveReason.cull
              : ((kit.status.toLowerCase() == 'dead' || kit.status.toLowerCase() == 'died')
                  ? ArchiveReason.dead
                  : null)),
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => RabbitDetailScreen(
          rabbit: kitRabbit,
        ),
      ),
    );
  }

  Future<void> _cancelFosterKit(Litter currentLitter, Kit fosteredKit) async {
    try {
      final allLitters = await _db.getLitters();
      final db = await _db.database;

      final detailsText = fosteredKit.details ?? '';
      final bool isCurrentSurrogate = fosteredKit.id.startsWith('foster_') ||
          fosteredKit.id.startsWith('F-') ||
          detailsText.toLowerCase().contains('fostered from');

      Litter? birthLitter;
      Litter? surrogateLitter;
      String? originalKitId;

      if (isCurrentSurrogate) {
        // Kit is in the surrogate litter -> return to original mother's litter
        surrogateLitter = currentLitter;

        // Check if ID encodes source: foster_<sourceLitterId>_<kitId>
        if (fosteredKit.id.startsWith('foster_')) {
          final parts = fosteredKit.id.split('_');
          if (parts.length >= 3) {
            final sourceLitterId = parts[1];
            originalKitId = parts.sublist(2).join('_');
            birthLitter = allLitters.where((l) => l.id == sourceLitterId).firstOrNull;
          }
        }

        // Try extracting dam name from details: "Fostered from <name>"
        if (birthLitter == null) {
          final matchFrom = RegExp(r'Fostered from ([^\n•\[]+)', caseSensitive: false).firstMatch(detailsText);
          if (matchFrom != null) {
            final originalDamName = matchFrom.group(1)?.trim();
            if (originalDamName != null && originalDamName.isNotEmpty) {
              birthLitter = allLitters.where((l) =>
                l.id != currentLitter.id &&
                (l.doeName.toLowerCase() == originalDamName.toLowerCase() ||
                 l.dam.toLowerCase() == originalDamName.toLowerCase() ||
                 l.doeName.toLowerCase().contains(originalDamName.toLowerCase()) ||
                 originalDamName.toLowerCase().contains(l.doeName.toLowerCase()))
              ).firstOrNull;
            }
          }
        }

        // Fallback: look for any other litter with a kit marked 'Fostered'
        birthLitter ??= allLitters.where((l) =>
          l.id != currentLitter.id &&
          l.kits.any((k) => k.status.toLowerCase() == 'fostered')
        ).firstOrNull;

        if (birthLitter != null) {
          bool matched = false;
          final updatedBirthKits = birthLitter.kits.map((k) {
            if (!matched && (
              (originalKitId != null && k.id == originalKitId) ||
              k.id == fosteredKit.id ||
              k.status.toLowerCase() == 'fostered'
            )) {
              matched = true;
              return k.copyWith(status: 'Nursing', details: null);
            }
            return k;
          }).toList();

          if (!matched) {
            final cleanId = 'K-${birthLitter.kits.length + 1}';
            updatedBirthKits.add(fosteredKit.copyWith(
              id: cleanId,
              status: 'Nursing',
              details: null,
            ));
          }

          final birthAlive = updatedBirthKits.where((k) =>
            !k.isArchived &&
            k.status.toLowerCase() != 'dead' &&
            k.status.toLowerCase() != 'died' &&
            k.status.toLowerCase() != 'cull'
          ).length;

          await db.update('litters', {
            'kits': jsonEncode(updatedBirthKits.map((k) => k.toMap()).toList()),
            'currentAlive': birthAlive,
            'aliveBorn': birthAlive,
            'status': 'Nursing',
            'updatedAt': DateTime.now().toIso8601String(),
          }, where: 'id = ?', whereArgs: [birthLitter.id]);

          if (birthLitter.doeId.isNotEmpty) {
            await _db.restoreDoeNursingStatus(birthLitter.doeId, birthLitter.copyWith(aliveKits: birthAlive));
          }
        }

        // Remove ONLY this kit from surrogate litter (currentLitter)
        final updatedSurrogateKits = currentLitter.kits.where((k) => k.id != fosteredKit.id).toList();
        final surrogateAlive = updatedSurrogateKits.where((k) =>
          !k.isArchived &&
          k.status.toLowerCase() != 'dead' &&
          k.status.toLowerCase() != 'died' &&
          k.status.toLowerCase() != 'fostered'
        ).length;

        await db.update('litters', {
          'kits': jsonEncode(updatedSurrogateKits.map((k) => k.toMap()).toList()),
          'currentAlive': surrogateAlive,
          'aliveBorn': surrogateAlive,
          'updatedAt': DateTime.now().toIso8601String(),
        }, where: 'id = ?', whereArgs: [currentLitter.id]);

        await _db.checkAndUpdateDoeStatusIfLitterEmpty(currentLitter.doeId);

      } else {
        // Kit is currently sitting in original litter marked as 'Fostered'
        birthLitter = currentLitter;

        final matchTo = RegExp(r'Fostered to ([^\n•\[]+)', caseSensitive: false).firstMatch(detailsText);
        String? targetDoeName;
        if (matchTo != null) {
          targetDoeName = matchTo.group(1)?.trim();
          if (targetDoeName != null && targetDoeName.isNotEmpty) {
            surrogateLitter = allLitters.where((l) =>
              l.id != currentLitter.id &&
              (l.doeName.toLowerCase() == targetDoeName!.toLowerCase() ||
               l.dam.toLowerCase() == targetDoeName!.toLowerCase() ||
               l.doeName.toLowerCase().contains(targetDoeName!.toLowerCase()) ||
               targetDoeName!.toLowerCase().contains(l.doeName.toLowerCase()))
            ).firstOrNull;
          }
        }

        // Fallback: look for surrogate litter that has a kit referencing this birth dam/litter
        surrogateLitter ??= allLitters.where((l) =>
          l.id != currentLitter.id &&
          l.kits.any((k) =>
            k.id == 'foster_${birthLitter!.id}_${fosteredKit.id}' ||
            k.id == fosteredKit.id ||
            (k.details != null && k.details!.toLowerCase().contains('fostered from') && k.details!.contains(birthLitter!.doeName))
          )
        ).firstOrNull;

        if (surrogateLitter != null) {
          bool removed = false;
          final updatedTargetKits = surrogateLitter.kits.where((k) {
            if (!removed && (
              k.id == 'foster_${birthLitter!.id}_${fosteredKit.id}' ||
              k.id == fosteredKit.id ||
              (k.details != null && k.details!.toLowerCase().contains('fostered from') && k.color == fosteredKit.color)
            )) {
              removed = true;
              return false;
            }
            return true;
          }).toList();

          final targetAlive = updatedTargetKits.where((k) =>
            !k.isArchived &&
            k.status.toLowerCase() != 'dead' &&
            k.status.toLowerCase() != 'died' &&
            k.status.toLowerCase() != 'fostered'
          ).length;

          await db.update('litters', {
            'kits': jsonEncode(updatedTargetKits.map((k) => k.toMap()).toList()),
            'currentAlive': targetAlive,
            'aliveBorn': targetAlive,
            'updatedAt': DateTime.now().toIso8601String(),
          }, where: 'id = ?', whereArgs: [surrogateLitter.id]);

          await _db.checkAndUpdateDoeStatusIfLitterEmpty(surrogateLitter.doeId);
        }

        // Restore kit in birth (current) litter
        final updatedBirthKits = currentLitter.kits.map((k) {
          if (k.id == fosteredKit.id) {
            return k.copyWith(status: 'Nursing', details: null);
          }
          return k;
        }).toList();

        final birthAlive = updatedBirthKits.where((k) =>
          !k.isArchived &&
          k.status.toLowerCase() != 'dead' &&
          k.status.toLowerCase() != 'died' &&
          k.status.toLowerCase() != 'fostered'
        ).length;

        await db.update('litters', {
          'kits': jsonEncode(updatedBirthKits.map((k) => k.toMap()).toList()),
          'currentAlive': birthAlive,
          'aliveBorn': birthAlive,
          'status': 'Nursing',
          'updatedAt': DateTime.now().toIso8601String(),
        }, where: 'id = ?', whereArgs: [currentLitter.id]);

        if (currentLitter.doeId.isNotEmpty) {
          await _db.restoreDoeNursingStatus(currentLitter.doeId, currentLitter.copyWith(aliveKits: birthAlive));
        }
      }

      notifyDataChanged();
      await _refreshLitters();

      if (mounted) {
        final momName = birthLitter?.doeName.isNotEmpty == true ? birthLitter!.doeName : 'mother';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Foster cancelled. Kit returned to mother ($momName).'),
            backgroundColor: appSurface(0xFF7B6BA0),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Error cancelling foster: $e'), backgroundColor: Colors.red, behavior: SnackBarBehavior.floating),
        );
      }
    }
  }

  Future<void> _cancelKitSale(Litter litter, Kit kit) async {
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Cancel Sale',
      content: 'Are you sure, you want to cancel the sale?',
      cancelText: 'Cancel',
      confirmText: 'OK',
      confirmColor: kLilacDeep,
    );

    if (confirmed != true) return;

    try {
      final db = await _db.database;
      final dob = litter.kindleDate ?? litter.dob;
      final int ageDays = dob != null
          ? DateTime.now().difference(dob).inDays
          : litter.ageDays;
      final int weanDays = SettingsService.instance.weanAge * 7;
      final bool isWeanAgeReached = ageDays >= weanDays;
      final String lStatus = litter.status.toLowerCase().trim();

      String restoredStatus = 'Nursing';
      if (lStatus == 'quarantine') {
        restoredStatus = 'Quarantine';
      } else if (lStatus == 'growout' || lStatus == 'grow out' || lStatus == 'grow-out') {
        restoredStatus = 'GrowOut';
      } else if (lStatus == 'weaned' || isWeanAgeReached) {
        restoredStatus = 'Weaned';
      } else {
        restoredStatus = 'Nursing';
      }

      // 1. Delete matching finance transactions
      final cleanNumeric = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
      await db.delete(
        'transactions',
        where: 'litterId = ? AND (kitId = ? OR kitId = ? OR description LIKE ?)',
        whereArgs: [litter.id, kit.id, cleanNumeric, '%Kit ${litter.id}-${kit.id}%'],
      );

      // 2. Restore kit in litter
      final kitsList = _getOrGenerateLitterKits(litter);
      final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
      bool updated = false;
      final updatedKits = kitsList.map((k) {
        final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
        final bool isExactId = k.id == kit.id;
        final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
            (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
            kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
        if ((isExactId || isNumericMatch) && !updated) {
          updated = true;
          final cleanDetails = (k.details != null && (k.details!.toLowerCase().contains('sold to') || k.details!.toLowerCase().startsWith('sold'))) ? null : k.details;
          return k.copyWith(status: restoredStatus, price: null, details: cleanDetails);
        }
        return k;
      }).toList();

      final aliveCount = updatedKits.where((k) =>
        !k.isArchived &&
        k.status.toLowerCase() != 'dead' &&
        k.status.toLowerCase() != 'died' &&
        k.status.toLowerCase() != 'fostered'
      ).length;

      final updatedLitter = litter.copyWith(
        kits: updatedKits,
        aliveKits: aliveCount,
        status: (litter.status.toLowerCase() == 'sold' || litter.status.toLowerCase() == 'archived') ? restoredStatus : litter.status,
      );

      await _db.updateLitter(updatedLitter);

      if (updatedLitter.doeId.isNotEmpty) {
        await _db.restoreDoeNursingStatus(updatedLitter.doeId, updatedLitter);
      }

      notifyDataChanged();
      await _refreshLitters();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('Sale cancelled. Kit restored to $restoredStatus.'),
            backgroundColor: appSurface(0xFF7B6BA0),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Error cancelling sale: $e'), backgroundColor: Colors.red, behavior: SnackBarBehavior.floating),
        );
      }
    }
  }

  Future<void> _showReverseKitDiedDialog(Litter litter, Kit kit) async {
    final kitTag = _getKitDisplayTag(litter, kit);
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Bring Back to Life',
      content:
          'Do you want to cancel death / cull for Kit $kitTag and bring it back to active status in the nursery?',
      cancelText: 'Cancel',
      confirmText: 'Bring Back to Life',
      confirmColor: kLilacDeep,
    );

    if (confirmed == true) {
      await _reverseKitDied(litter, kit);
    }
  }

  Future<void> _reverseKitDied(Litter litter, Kit kit) async {
    try {
      final dob = litter.kindleDate ?? litter.dob;
      final int ageDays = dob != null
          ? DateTime.now().difference(dob).inDays
          : litter.ageDays;
      final int weanDays = SettingsService.instance.weanAge * 7;
      final String restoredStatus = (ageDays >= weanDays || litter.status.toLowerCase() == 'weaned')
          ? 'Weaned'
          : 'Nursing';

      final kitsList = _getOrGenerateLitterKits(litter);
      final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
      bool updated = false;
      final updatedKits = kitsList.map((k) {
        final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
        final bool isExactId = k.id == kit.id;
        final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
            (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
            kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
        if ((isExactId || isNumericMatch) && !updated) {
          updated = true;
          final bool wasPeanut = _isPeanutKit(litter, k);
          final List<String> keptParts = [];
          if (k.details != null && k.details!.isNotEmpty) {
            for (final p in k.details!.split('•').map((e) => e.trim())) {
              final lower = p.toLowerCase();
              if (lower.contains('fostered') || lower.contains('peanut')) {
                keptParts.add(p);
              }
            }
          }
          if (wasPeanut && !keptParts.any((p) => p.toLowerCase().contains('peanut'))) {
            keptParts.add('Peanut');
          }
          final String? cleanDetails = keptParts.isNotEmpty ? keptParts.join(' • ') : null;
          return k.copyWith(status: restoredStatus, details: cleanDetails);
        }
        return k;
      }).toList();

      final int newAlive = updatedKits.where((k) {
        final s = k.status.toLowerCase().trim();
        return !k.isArchived &&
            s != 'dead' &&
            s != 'died' &&
            s != 'deceased' &&
            s != 'sold' &&
            s != 'butchered' &&
            s != 'cull' &&
            s != 'culled' &&
            s != 'fostered';
      }).length;

      final int deadCount = updatedKits.where((k) {
        final s = k.status.toLowerCase().trim();
        return s == 'dead' || s == 'died' || s == 'deceased' || s == 'cull' || s == 'culled';
      }).length;

      final updatedLitter = litter.copyWith(
        kits: updatedKits,
        aliveKits: newAlive,
        deadKits: deadCount,
        status: (litter.status.toLowerCase() == 'died' || litter.status.toLowerCase() == 'archived')
            ? restoredStatus
            : litter.status,
      );

      await _db.updateLitter(updatedLitter);

      if (updatedLitter.doeId.isNotEmpty) {
        await _db.restoreDoeNursingStatus(updatedLitter.doeId, updatedLitter);
      }

      notifyDataChanged();
      await _refreshLitters();

      if (mounted) {
        final kitTag = _getKitDisplayTag(litter, kit);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('Kit $kitTag restored to $restoredStatus.'),
            backgroundColor: appSurface(0xFF2E7B32),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Error restoring kit: $e'), backgroundColor: Colors.red, behavior: SnackBarBehavior.floating),
        );
      }
    }
  }

  void _promoteKitToMature(Litter litter, Kit kit, {bool isGrowOut = false}) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddRabbitScreen(
          isAddToHerd: true,
          sourceLitter: litter,
          sourceKit: kit,
          onRabbitAdded: () {
            _refreshLitters();
          },
        ),
      ),
    );
    if (result == true) {
      await _refreshLitters();
    }
  }

  void _showSellLitterDialog(Litter litter) {
    final TextEditingController priceController = TextEditingController();
    final TextEditingController buyerController = TextEditingController();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85,
          ),
          decoration: BoxDecoration(
            color: kAppCardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header matching Log Birth purple theme
              Container(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
                decoration: BoxDecoration(
                  color: appSurface(0xFFEADBEE),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                child: Column(
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: appSurface(0xFF4A3E6D).withOpacity(0.3),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Sell Litter',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: appColor(0xFF4A3E6D),
                            letterSpacing: 0.3,
                          ),
                        ),
                        GestureDetector(
                          onTap: () => Navigator.pop(context),
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: kAppCardWhite.withOpacity(0.6),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(Icons.close_rounded, color: appColor(0xFF4A3E6D), size: 20),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: appSurface(0xFFF7F2FA),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: appSurface(0xFFE8DFFA)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Litter ${litter.id}',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: appColor(0xFF4A3E6D),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${litter.doeName} x ${litter.buckName ?? 'Unknown'} • ${litter.aliveKits} active kits',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: appColor(0xFF787774),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'SALE PRICE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: appColor(0xFF6B2D6D),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: priceController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          hintText: '0.00',
                          prefixText: '${FormatUtils.currencySymbol} ',
                          filled: true,
                          fillColor: kAppCardWhite,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: appSurface(0xFFE0D8ED), width: 1.5),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: appSurface(0xFF7B6BA0),
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'BUYER NAME',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: appColor(0xFF6B2D6D),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      FutureBuilder<List<Map<String, dynamic>>>(
                        future: _db.getContacts(),
                        builder: (context, snapshot) {
                          final contacts = snapshot.data ?? [];
                          return Autocomplete<String>(
                            initialValue: TextEditingValue(text: buyerController.text),
                            optionsBuilder: (TextEditingValue textEditingValue) {
                              if (textEditingValue.text.isEmpty) {
                                return const Iterable<String>.empty();
                              }
                              return contacts
                                  .map((c) => c['name'] as String)
                                  .where((name) => name.toLowerCase().contains(textEditingValue.text.toLowerCase()));
                            },
                            onSelected: (String selection) {
                              buyerController.text = selection;
                            },
                            fieldViewBuilder: (context, fieldController, focusNode, onFieldSubmitted) {
                              fieldController.addListener(() {
                                buyerController.text = fieldController.text;
                              });
                              return TextField(
                                controller: fieldController,
                                focusNode: focusNode,
                                onSubmitted: (value) => onFieldSubmitted(),
                                decoration: InputDecoration(
                                  hintText: 'Select or enter buyer',
                                  filled: true,
                                  fillColor: kAppCardWhite,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(color: appSurface(0xFFE0D8ED), width: 1.5),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: appSurface(0xFF7B6BA0),
                                      width: 2,
                                    ),
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () async {
                      Navigator.pop(context);

                      final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                      if (litterIndex != -1) {
                        final updatedKits = litters[litterIndex].kits.map((k) {
                          if (k.status.toLowerCase() != 'dead' && k.status.toLowerCase() != 'died' && k.status.toLowerCase() != 'sold') {
                            return k.copyWith(
                              status: 'Sold',
                              details: 'Sold to ${buyerController.text}',
                              price: double.tryParse(priceController.text),
                            );
                          }
                          return k;
                        }).toList();

                        final int liveCount = updatedKits.where((k) {
                          final s = k.status.toLowerCase().trim();
                          return s != 'dead' && s != 'died' && s != 'deceased';
                        }).length;

                        final updatedLitter = litters[litterIndex].copyWith(
                          kits: updatedKits,
                          status: 'Sold',
                          aliveKits: liveCount,
                        );
                        await _db.updateLitter(updatedLitter);
                        await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);

                        final salePrice = double.tryParse(priceController.text);
                        if (salePrice != null && salePrice > 0) {
                          final transaction = finance.Transaction(
                            id: 'txn_${DateTime.now().millisecondsSinceEpoch}',
                            type: finance.TransactionType.income,
                            category: finance.TransactionCategory.soldKit,
                            amount: salePrice,
                            date: DateTime.now(),
                            description: 'Sold Litter ${litter.id}',
                            notes: buyerController.text.isNotEmpty ? 'Buyer: ${buyerController.text}' : null,
                            linkType: finance.LinkType.litter,
                            litterId: litter.id,
                          );
                          await _db.insertTransaction(transaction);
                        }

                        await _loadLitters();

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
            duration: const Duration(milliseconds: 800),
                              content: Text('Litter marked as sold'),
                              backgroundColor: appSurface(0xFF6B2D6D),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: appSurface(0xFFEDE8F5),
                      foregroundColor: appColor(0xFF6B2D6D),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      'Record Sale',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: appColor(0xFF6B2D6D),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _cancelKitReservation(Litter litter, Kit kit) async {
    _searchFocusNode.canRequestFocus = false;
    FocusManager.instance.primaryFocus?.unfocus();
    final kitTag = _getKitDisplayTag(litter, kit);
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Cancel Reservation',
      content: 'Do you want to cancel the reservation for Kit $kitTag and restore it to available status?',
      cancelText: 'Keep',
      confirmText: 'Cancel Reservation',
      confirmColor: appColor(0xFFD32F2F),
    );
    _searchFocusNode.canRequestFocus = false;
    FocusManager.instance.primaryFocus?.unfocus();

    if (confirmed == true) {
      final litterIndex = litters.indexWhere((l) => l.id == litter.id);
      if (litterIndex != -1) {
        final currentLitter = litters[litterIndex];
        final kitsList = _getOrGenerateLitterKits(currentLitter);
        final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
        bool updated = false;
        final updatedKits = kitsList.map((k) {
          final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
          final bool isExactId = k.id == kit.id;
          final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
              (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
              kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
          if ((isExactId || isNumericMatch) && !updated) {
            updated = true;
            String? cleanDetails;
            if (k.details != null && k.details!.toLowerCase().contains('fostered')) {
              final fosterParts = k.details!.split('•').where((p) => p.toLowerCase().contains('fostered')).toList();
              cleanDetails = fosterParts.isNotEmpty ? fosterParts.first.trim() : null;
            } else {
              cleanDetails = null;
            }
            return k.copyWith(details: cleanDetails);
          }
          return k;
        }).toList();

        final updatedLitter = currentLitter.copyWith(kits: updatedKits);
        await _db.updateLitter(updatedLitter);
        notifyDataChanged();
        await _refreshLitters();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Reservation cancelled for Kit $kitTag.'),
              duration: const Duration(milliseconds: 800),
            ),
          );
        }
      }
    }
  }

  Future<void> _showReserveKitDialog(Litter litter, Kit kit) async {
    _searchFocusNode.canRequestFocus = false;
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();

    final TextEditingController buyerController = TextEditingController();
    final TextEditingController phoneController = TextEditingController();
    final TextEditingController usernameController = TextEditingController();
    final TextEditingController salesAmountController = TextEditingController(
      text: kit.price != null && kit.price! > 0 ? kit.price!.toStringAsFixed(2) : '',
    );
    final TextEditingController depositAmountController = TextEditingController();
    DateTime pickupDate = DateTime.now().add(const Duration(days: 7));

    final bool isEditing = kit.status.toLowerCase() == 'reserved' ||
        (kit.details != null && kit.details!.toLowerCase().contains('reserved:'));

    // If existing details has reservation info, prefill
    if (kit.details != null && kit.details!.toLowerCase().contains('reserved:')) {
      final fullDetails = kit.details!;
      final resIdx = fullDetails.toLowerCase().indexOf('reserved:');
      if (resIdx != -1) {
        final resContent = fullDetails.substring(resIdx + 'reserved:'.length).trim();
        final parts = resContent.split('•').map((p) => p.trim()).toList();
        for (final p in parts) {
          final pLower = p.toLowerCase();
          if (pLower.startsWith('tel:')) {
            phoneController.text = p.substring(4).trim();
          } else if (p.startsWith('@')) {
            usernameController.text = p.substring(1).trim();
          } else if (pLower.startsWith('deposit:')) {
            final cleaned = p.replaceAll(RegExp(r'[^0-9.]'), '');
            if (cleaned.isNotEmpty) {
              depositAmountController.text = cleaned;
            }
          } else if (pLower.startsWith('pickup:')) {
            final dateStr = p.substring(7).trim();
            try {
              pickupDate = DateFormat('MMM d, yyyy').parse(dateStr);
            } catch (_) {
              try {
                pickupDate = DateFormat('yyyy-MM-dd').parse(dateStr);
              } catch (_) {}
            }
          } else if (buyerController.text.isEmpty &&
              !pLower.startsWith('tel:') &&
              !p.startsWith('@') &&
              !pLower.startsWith('deposit:') &&
              !pLower.startsWith('pickup:') &&
              p.isNotEmpty) {
            buyerController.text = p;
          }
        }
      }
    }

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.88,
            ),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top Header matching Log Birth purple theme
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFE6BEFE),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        isEditing
                            ? 'Edit Reservation'
                            : 'Reserve Kit',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: appColor(0xFF2C2C2E),
                          letterSpacing: 0.3,
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          _searchFocusNode.canRequestFocus = false;
                          FocusManager.instance.primaryFocus?.unfocus();
                          Navigator.pop(context);
                        },
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: kAppCardWhite.withOpacity(0.6),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.close_rounded, color: appColor(0xFF2C2C2E), size: 20),
                        ),
                      ),
                    ],
                  ),
                ),

                Flexible(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Kit Summary Info Box
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: appSurface(0xFFF7F2FA),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: appSurface(0xFFE8DFFA)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Kit ${_getKitDisplayTag(litter, kit)}',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF4A3E6D),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '${kit.sex == 'M' ? 'Buck' : (kit.sex == 'F' ? 'Doe' : 'Unknown')} • ${kit.color.isNotEmpty ? kit.color : 'Unknown'} • ${kit.weight} ${FormatUtils.weightUnit}',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: appColor(0xFF787774),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 1. Buyer name
                        Text(
                          'Buyer name',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: buyerController,
                          textCapitalization: TextCapitalization.words,
                          decoration: InputDecoration(
                            prefixIcon: Icon(Icons.person_outline, size: 20, color: appColor(0xFF7B6BA0)),
                            filled: true,
                            fillColor: kAppCardWhite,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC), width: 1.2),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.8),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 2. Phone number
                        Text(
                          'Phone number',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: phoneController,
                          keyboardType: TextInputType.phone,
                          inputFormatters: [PhoneNumberFormatter()],
                          decoration: InputDecoration(
                            prefixIcon: Icon(Icons.phone_outlined, size: 20, color: appColor(0xFF7B6BA0)),
                            filled: true,
                            fillColor: kAppCardWhite,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC), width: 1.2),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.8),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 3. User name
                        Text(
                          'User name',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: usernameController,
                          decoration: InputDecoration(
                            prefixIcon: Icon(Icons.alternate_email, size: 19, color: appColor(0xFF7B6BA0)),
                            filled: true,
                            fillColor: kAppCardWhite,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC), width: 1.2),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.8),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 4 & 5. Sales amount & Deposit amount
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Sales amount',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: appColor(0xFF4F4F56),
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  TextField(
                                    controller: salesAmountController,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: InputDecoration(
                                      prefixText: '${FormatUtils.currencySymbol} ',
                                      filled: true,
                                      fillColor: kAppCardWhite,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(color: appSurface(0xFFC7C7CC), width: 1.2),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.8),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Deposit amount',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: appColor(0xFF4F4F56),
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  TextField(
                                    controller: depositAmountController,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: InputDecoration(
                                      prefixText: '${FormatUtils.currencySymbol} ',
                                      filled: true,
                                      fillColor: kAppCardWhite,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(color: appSurface(0xFFC7C7CC), width: 1.2),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.8),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // 6. Pick up date
                        Text(
                          'Pick up date',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: pickupDate,
                              firstDate: DateTime.now().subtract(const Duration(days: 30)),
                              lastDate: DateTime.now().add(const Duration(days: 365)),
                              builder: (context, child) {
                                if (isAppDark) return child!;
        return Theme(
                                  data: Theme.of(context).copyWith(
                                    colorScheme: ColorScheme.light(
                                      primary: appColor(0xFF7B6BA0),
                                      onPrimary: Colors.white,
                                      surface: Colors.white,
                                      onSurface: appColor(0xFF2C2C2E),
                                    ),
                                  ),
                                  child: child!,
                                );
                              },
                            );
                            if (picked != null) {
                              setModalState(() => pickupDate = picked);
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                            decoration: BoxDecoration(
                              color: kAppCardWhite,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: appSurface(0xFFC7C7CC), width: 1.2),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  DateFormat('EEEE, MMM d, yyyy').format(pickupDate),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: appColor(0xFF4F4F56),
                                  ),
                                ),
                                Icon(Icons.calendar_today_rounded, size: 18, color: appColor(0xFF7B6BA0)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
                ),

                // Save / Cancel Actions
                () {
                  Future<void> saveReservation() async {
                    final buyerName = buyerController.text.trim();
                    final phone = phoneController.text.trim();
                    final userName = usernameController.text.trim();
                    final salesAmt = double.tryParse(salesAmountController.text.trim());
                    final depositAmt = double.tryParse(depositAmountController.text.trim());
                    final pickupFormatted = DateFormat('MMM d, yyyy').format(pickupDate);

                    List<String> resParts = [];
                    if (buyerName.isNotEmpty) resParts.add(buyerName);
                    if (phone.isNotEmpty) resParts.add('Tel: $phone');
                    if (userName.isNotEmpty) resParts.add('@$userName');
                    if (depositAmt != null && depositAmt > 0) resParts.add('Deposit: ${FormatUtils.currencySymbol}${depositAmt.toStringAsFixed(2)}');
                    resParts.add('Pickup: $pickupFormatted');

                    final reservationText = 'Reserved: ${resParts.join(' • ')}';

                    FocusManager.instance.primaryFocus?.unfocus();
                    _searchFocusNode.canRequestFocus = false;
                    Navigator.pop(context);

                    final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                    if (litterIndex != -1) {
                      final currentLitter = litters[litterIndex];
                      List<Kit> kitsList = _getOrGenerateLitterKits(currentLitter);

                      final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
                      bool updated = false;
                      final updatedKits = kitsList.map((k) {
                        final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
                        final bool isExactId = k.id == kit.id;
                        final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
                            (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
                            kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
                        if ((isExactId || isNumericMatch) && !updated) {
                          updated = true;
                          String newDetails = reservationText;
                          if (k.details != null && k.details!.isNotEmpty) {
                            if (k.details!.toLowerCase().contains('fostered')) {
                              final fosterParts = k.details!.split('•').where((p) => p.toLowerCase().contains('fostered')).toList();
                              if (fosterParts.isNotEmpty) {
                                newDetails = '${fosterParts.first.trim()} • $reservationText';
                              }
                            }
                          }
                          return k.copyWith(
                            details: newDetails,
                            price: salesAmt ?? k.price,
                          );
                        }
                        return k;
                      }).toList();

                      final updatedLitter = currentLitter.copyWith(kits: updatedKits);
                      await _db.updateLitter(updatedLitter);
                      notifyDataChanged();
                      await _refreshLitters();

                      if (mounted) {
                        final kitTag = _getKitDisplayTag(litter, kit);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(isEditing ? 'Kit $kitTag reservation updated.' : 'Kit $kitTag marked as Reserved.'),
                            duration: const Duration(milliseconds: 800),
                          ),
                        );
                      }
                    }
                  }

                  return Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    child: isEditing
                        ? Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 50,
                                  child: ElevatedButton(
                                    onPressed: () async {
                                      FocusManager.instance.primaryFocus?.unfocus();
                                      _searchFocusNode.canRequestFocus = false;
                                      Navigator.pop(context);
                                      await _cancelKitReservation(litter, kit);
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: appSurface(0xFFE2BFFB),
                                      foregroundColor: appColor(0xFF4A3E6D),
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        side: BorderSide(color: appSurface(0xFFC9A2EC), width: 1.2),
                                      ),
                                    ),
                                    child: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        'Cancel Reservation',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: SizedBox(
                                  height: 50,
                                  child: ElevatedButton(
                                    onPressed: () => saveReservation(),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: appSurface(0xFFE2BFFB),
                                      foregroundColor: appColor(0xFF4A3E6D),
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        side: BorderSide(color: appSurface(0xFFC9A2EC), width: 1.2),
                                      ),
                                    ),
                                    child: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        'Save Edits',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: ElevatedButton(
                              onPressed: () => saveReservation(),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: appSurface(0xFFE2BFFB),
                                foregroundColor: appColor(0xFF4A3E6D),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: BorderSide(color: appSurface(0xFFC9A2EC), width: 1.2),
                                ),
                              ),
                              child: const Text(
                                'Save Reservation',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ),
                          ),
                  );
                }(),
              ],
            ),
          ),
        ),
      ),
    );
    _searchFocusNode.canRequestFocus = false;
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _showSellKitDialog(Litter litter, Kit kit) {
    final TextEditingController priceController = TextEditingController(
      text: kit.price != null && kit.price! > 0 ? kit.price!.toStringAsFixed(2) : '',
    );
    final TextEditingController buyerController = TextEditingController();
    if (kit.details != null && kit.details!.toLowerCase().contains('reserved:')) {
      final resIdx = kit.details!.toLowerCase().indexOf('reserved:');
      final afterRes = kit.details!.substring(resIdx + 'reserved:'.length).trim();
      final parts = afterRes.split('•').map((p) => p.trim()).toList();
      for (final p in parts) {
        final pLower = p.toLowerCase();
        if (!pLower.startsWith('tel:') && !p.startsWith('@') && !pLower.startsWith('deposit:') && !pLower.startsWith('pickup:') && p.isNotEmpty) {
          buyerController.text = p;
          break;
        }
      }
    }
    DateTime soldDate = DateTime.now();
    bool markAsSold = false;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.85,
            ),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header matching Log Birth purple theme
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFE6BEFE),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Sell Kit',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: appColor(0xFF2C2C2E),
                          letterSpacing: 0.3,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: kAppCardWhite.withOpacity(0.6),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.close_rounded, color: appColor(0xFF2C2C2E), size: 20),
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: appSurface(0xFFF7F2FA),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: appSurface(0xFFE8DFFA)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                'Kit ${_getKitDisplayTag(litter, kit)}',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF4A3E6D),
                                ),
                              ),
                              Text(
                                '${kit.sex == 'M' ? 'Buck' : 'Doe'} • ${kit.color} • ${kit.weight} ${FormatUtils.weightUnit}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: appColor(0xFF787774),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Mark as sold Toggle
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Mark as sold',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: appColor(0xFF2C2C2E),
                              ),
                            ),
                            Switch(
                              value: markAsSold,
                              activeColor: appColor(0xFF8B5CF6),
                              onChanged: (val) {
                                setModalState(() {
                                  markAsSold = val;
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Date Sold Calendar Picker
                        Text(
                          'Date sold',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 8),
                        InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: soldDate,
                              firstDate: DateTime(2000),
                              lastDate: DateTime.now().add(const Duration(days: 365)),
                              builder: (context, child) {
                                if (isAppDark) return child!;
        return Theme(
                                  data: Theme.of(context).copyWith(
                                    colorScheme: ColorScheme.light(
                                      primary: appColor(0xFF7B6BA0),
                                      onPrimary: Colors.white,
                                      surface: Colors.white,
                                      onSurface: appColor(0xFF2C2C2E),
                                    ),
                                  ),
                                  child: child!,
                                );
                              },
                            );
                            if (picked != null) {
                              setModalState(() => soldDate = picked);
                            }
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                            decoration: BoxDecoration(
                              color: kAppCardWhite,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: appSurface(0xFFC7C7CC), width: 1.5),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  FormatUtils.formatDate(soldDate),
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: appColor(0xFF2C2C2E),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Icon(
                                  Icons.calendar_today_outlined,
                                  size: 20,
                                  color: appColor(0xFF7B6BA0),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (!markAsSold) ...[
                          const SizedBox(height: 20),
                          Text(
                            'Sale price',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF4F4F56),
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: priceController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: kAppCardWhite,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFFC7C7CC), width: 1.5),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: appSurface(0xFF7B6BA0),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            'Buyer name',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF4F4F56),
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 8),
                          FutureBuilder<List<Map<String, dynamic>>>(
                            future: _db.getContacts(),
                            builder: (context, snapshot) {
                              final contacts = snapshot.data ?? [];
                              return Autocomplete<String>(
                                initialValue: TextEditingValue(text: buyerController.text),
                                optionsBuilder: (TextEditingValue textEditingValue) {
                                  if (textEditingValue.text.isEmpty) {
                                    return const Iterable<String>.empty();
                                  }
                                  return contacts
                                      .map((c) => c['name'] as String)
                                      .where((name) => name.toLowerCase().contains(textEditingValue.text.toLowerCase()));
                                },
                                onSelected: (String selection) {
                                  buyerController.text = selection;
                                },
                                fieldViewBuilder: (context, fieldController, focusNode, onFieldSubmitted) {
                                  fieldController.addListener(() {
                                    buyerController.text = fieldController.text;
                                  });
                                  return TextField(
                                    controller: fieldController,
                                    focusNode: focusNode,
                                    onSubmitted: (value) => onFieldSubmitted(),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: kAppCardWhite,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(color: appSurface(0xFFC7C7CC), width: 1.5),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(
                                          color: appSurface(0xFF7B6BA0),
                                          width: 2,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: () async {
                        Navigator.pop(context);

                        final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                        if (litterIndex != -1) {
                          final currentLitter = litters[litterIndex];
                          List<Kit> kitsList = _getOrGenerateLitterKits(currentLitter);

                          final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
                          bool updated = false;
                          final bool isDirectSold = markAsSold;
                          final updatedKits = kitsList.map((k) {
                            final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
                            final bool isExactId = k.id == kit.id;
                            final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
                                (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
                                kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
                            if ((isExactId || isNumericMatch) && !updated) {
                              updated = true;
                              return k.copyWith(
                                status: 'Sold',
                                details: isDirectSold
                                    ? 'Sold'
                                    : (buyerController.text.isNotEmpty ? 'Sold to ${buyerController.text}' : 'Sold'),
                                price: isDirectSold ? null : double.tryParse(priceController.text),
                              );
                            }
                            return k;
                          }).toList();

                          final int liveCount = updatedKits.where((k) {
                            final s = k.status.toLowerCase().trim();
                            return s != 'dead' && s != 'died' && s != 'deceased';
                          }).length;

                          final bool hasActiveNestKit = updatedKits.any((k) {
                            final st = k.status.toLowerCase().trim();
                            final details = (k.details ?? '').toLowerCase();
                            final bool isTerminal = st == 'dead' ||
                                st == 'died' ||
                                st == 'deceased' ||
                                st == 'sold' ||
                                st == 'butchered' ||
                                st == 'cull' ||
                                st == 'culled';
                            final bool isIndependent = st.contains('grow') ||
                                st == 'promoted' ||
                                st == 'herd' ||
                                st == 'added to herd' ||
                                details.contains('grow-out') ||
                                details.contains('grow out');
                            final bool isFosteredOut = st == 'fostered' || details.contains('fostered to');
                            return !k.isArchived && !isTerminal && !isIndependent && !isFosteredOut;
                          });

                          final updatedLitter = currentLitter.copyWith(
                            kits: updatedKits,
                            aliveKits: liveCount,
                            status: !hasActiveNestKit ? 'archived' : currentLitter.status,
                          );
                          await _db.updateLitter(updatedLitter);
                          await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);

                          // Create or update finance transaction for kit sale with selected date if not direct sold
                          if (!isDirectSold) {
                            final salePrice = double.tryParse(priceController.text);
                            if (salePrice != null && salePrice > 0) {
                              final existingTxn = await _db.getTransactionForKit(litter.id, kit.id.toString());
                              if (existingTxn != null) {
                                final updatedTxn = existingTxn.copyWith(
                                  amount: salePrice,
                                  date: soldDate,
                                  notes: buyerController.text.isNotEmpty ? 'Sold to ${buyerController.text}' : null,
                                  buyerInfo: buyerController.text.isNotEmpty ? buyerController.text : null,
                                  kitColor: kit.color,
                                  kitSex: kit.sex,
                                );
                                await _db.updateTransaction(updatedTxn);
                              } else {
                                final transaction = finance.Transaction(
                                  id: 'txn_${DateTime.now().millisecondsSinceEpoch}',
                                  type: finance.TransactionType.income,
                                  category: finance.TransactionCategory.soldKit,
                                  amount: salePrice,
                                  date: soldDate,
                                  description: 'Sold Kit ${litter.id}-${kit.id}',
                                  notes: buyerController.text.isNotEmpty ? 'Sold to ${buyerController.text}' : null,
                                  linkType: finance.LinkType.litter,
                                  litterId: litter.id,
                                  kitId: kit.id.toString(),
                                  kitColor: kit.color,
                                  kitSex: kit.sex,
                                  buyerInfo: buyerController.text.isNotEmpty ? buyerController.text : null,
                                );
                                await _db.insertTransaction(transaction);
                              }
                            }
                          }

                          notifyDataChanged();
                          await _refreshLitters();
                        }

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
            duration: const Duration(milliseconds: 800),
                              content: Text('Kit marked as sold'),
                              backgroundColor: appSurface(0xFF6B2D6D),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: appSurface(0xFFE6BEFE),
                        foregroundColor: appColor(0xFF2C2C2E),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'Record Sale',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: appColor(0xFF2C2C2E),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showKitHealthRecord(Litter litter, Kit kit) {
    DateTime selectedDate = DateTime.now();
    const List<String> conditionOptions = [
      'Deworming',
      'Nest Box Eye',
      'Vaccination',
      'Grooming',
      'Bloat',
      'Diarrhea',
      'Nasal Discharge',
      'GI Statis',
      'Teeth grinding',
      'Mites',
      '+ Custom',
    ];
    String selectedCondition = 'Deworming';
    final customConditionController = TextEditingController();
    final treatmentController = TextEditingController();
    final notesController = TextEditingController();
    bool isSaving = false;
    String currentDetails = kit.details ?? '';

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.9,
            ),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 1. Top Header matching Log Birth purple theme
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFE6BEFE),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Record Health',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: appColor(0xFF2C2C2E),
                          letterSpacing: 0.3,
                        ),
                      ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: kAppCardWhite.withOpacity(0.6),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.close_rounded, color: appColor(0xFF2C2C2E), size: 20),
                        ),
                      ),
                    ],
                  ),
                ),

                // 2. Form Content
                Flexible(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Kit Summary Info Box
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: appSurface(0xFFF7F2FA),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: appSurface(0xFFE8DFFA)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Kit ${_getKitDisplayTag(litter, kit)}',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF4A3E6D),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '${kit.sex == 'M' ? 'Buck' : (kit.sex == 'F' ? 'Doe' : 'Unknown')} • ${kit.color.isNotEmpty ? kit.color : 'Unknown'} • ${kit.weight} ${FormatUtils.weightUnit}',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: appColor(0xFF787774),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Date of entry
                        Text(
                          'Date of entry',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: selectedDate,
                              firstDate: DateTime(2000),
                              lastDate: DateTime.now().add(const Duration(days: 365)),
                              builder: (context, child) {
                                if (isAppDark) return child!;
        return Theme(
                                  data: Theme.of(context).copyWith(
                                    colorScheme: ColorScheme.light(
                                      primary: appColor(0xFF7B6BA0),
                                      onPrimary: Colors.white,
                                      surface: Colors.white,
                                      onSurface: appColor(0xFF2C2C2E),
                                    ),
                                  ),
                                  child: child!,
                                );
                              },
                            );
                            if (picked != null) {
                              setModalState(() => selectedDate = picked);
                            }
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                            decoration: BoxDecoration(
                              color: kAppCardWhite,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: appSurface(0xFFC7C7CC)),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  FormatUtils.formatDate(selectedDate),
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: appColor(0xFF2C2C2E),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Icon(
                                  Icons.calendar_today_outlined,
                                  size: 20,
                                  color: appColor(0xFF7B6BA0),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // CONDITION (Instead of Type)
                        Text(
                          'Condition',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<String>(
                          value: selectedCondition,
                          isExpanded: true,
                          icon: Icon(Icons.keyboard_arrow_down, color: appColor(0xFF4A3E6D)),
                          selectedItemBuilder: (BuildContext context) {
                            return conditionOptions.map((c) => Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                c,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  fontStyle: c == '+ Custom' ? FontStyle.italic : FontStyle.normal,
                                  color: c == '+ Custom' ? appColor(0xFF8B5CF6) : appColor(0xFF4F4F56),
                                ),
                              ),
                            )).toList();
                          },
                          decoration: InputDecoration(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: appSurface(0xFF7B6BA0),
                                width: 1.5,
                              ),
                            ),
                            filled: true,
                            fillColor: kAppCardWhite,
                          ),
                          items: conditionOptions.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final c = entry.value;
                            final isAlt = idx % 2 == 1;
                            return DropdownMenuItem<String>(
                              value: c,
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isAlt ? appSurface(0xFFF6F0FD) : kAppCardWhite,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  c,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    fontStyle: c == '+ Custom' ? FontStyle.italic : FontStyle.normal,
                                    color: c == '+ Custom' ? appColor(0xFF8B5CF6) : appColor(0xFF4F4F56),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                          onChanged: (value) {
                            if (value != null) {
                              setModalState(() => selectedCondition = value);
                            }
                          },
                        ),

                        // If + Custom selected, show custom condition field
                        if (selectedCondition == '+ Custom') ...[
                          const SizedBox(height: 12),
                          Text(
                            'Custom condition',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF7B6BA0),
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: customConditionController,
                            textCapitalization: TextCapitalization.words,
                            decoration: InputDecoration(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: appSurface(0xFF7B6BA0),
                                  width: 1.5,
                                ),
                              ),
                              filled: true,
                              fillColor: kAppCardWhite,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),

                        // TREATMENT (Replaces Condition/issue)
                        Text(
                          'Treatment',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: treatmentController,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: appSurface(0xFF7B6BA0),
                                width: 1.5,
                              ),
                            ),
                            filled: true,
                            fillColor: kAppCardWhite,
                          ),
                        ),
                        // Treatments already recorded for this kit (trash to delete)
                        for (final part in _kitHealthParts(currentDetails))
                          Padding(
                            padding: const EdgeInsets.only(top: 8, left: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '• $part',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: appColor(0xFF7B6BA0),
                                    ),
                                  ),
                                ),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () async {
                                    final nd = _removeDetailPart(currentDetails, part);
                                    setModalState(() => currentDetails = nd);
                                    await _updateKit(litter, kit,
                                        (k) => k.copyWith(details: nd.isEmpty ? null : nd));
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(Icons.delete_outline, size: 20, color: appColor(0xFFD44C47)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 16),

                        // NOTES
                        Text(
                          'Notes',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: notesController,
                          minLines: 1,
                          maxLines: 2,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: appSurface(0xFF7B6BA0),
                                width: 1.5,
                              ),
                            ),
                            filled: true,
                            fillColor: kAppCardWhite,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // 3. Save Record Button (Lilac color different from top heather banner)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: isSaving
                          ? null
                          : () async {
                              setModalState(() => isSaving = true);
                              final String finalCondition = selectedCondition == '+ Custom'
                                  ? (customConditionController.text.trim().isNotEmpty
                                      ? customConditionController.text.trim()
                                      : 'Custom')
                                  : selectedCondition;
                              final String treatment = treatmentController.text.trim();
                              final String notes = notesController.text.trim();
                              final String healthSummary = treatment.isNotEmpty
                                  ? '$finalCondition: $treatment'
                                  : finalCondition;

                              try {
                                final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                                if (litterIndex != -1) {
                                  final currentLitter = litters[litterIndex];
                                  final kitsList = _getOrGenerateLitterKits(currentLitter);
                                  final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
                                  bool updated = false;
                                  final updatedKits = kitsList.map((k) {
                                    final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
                                    final bool isExactId = k.id == kit.id;
                                    final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
                                        (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
                                        kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
                                    if ((isExactId || isNumericMatch) && !updated) {
                                      updated = true;
                                      // Keep earlier treatments; add this one with its date
                                      final entry = '$healthSummary (${FormatUtils.formatDate(selectedDate)})';
                                      final existingDetails = (k.details ?? '').trim();
                                      final newDetails = existingDetails.isEmpty ? entry : '$existingDetails • $entry';
                                      return k.copyWith(details: newDetails);
                                    }
                                    return k;
                                  }).toList();

                                  final updatedLitter = currentLitter.copyWith(kits: updatedKits);
                                  await _db.updateLitter(updatedLitter);
                                }

                                final rabbitId = kit.id.isNotEmpty ? kit.id : '${litter.id}_kit';
                                await _db.addHealthRecord(
                                  rabbitId,
                                  finalCondition,
                                  selectedDate,
                                  treatment.isNotEmpty ? treatment : finalCondition,
                                  null,
                                  notes.isNotEmpty ? notes : null,
                                );

                                await _refreshLitters();
                              } catch (_) {}

                              if (mounted) {
                                Navigator.pop(context);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Health record saved for Kit ${_getKitDisplayTag(litter, kit)}'),
                                    backgroundColor: appSurface(0xFF7B6BA0),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: appSurface(0xFFE2BFFB),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: isSaving
                          ? SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: appColor(0xFF4A3E6D),
                              ),
                            )
                          : Text(
                              'Save Record',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: appColor(0xFF4A3E6D),
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showButcherKitDialog(Litter litter, Kit kit) {
    final TextEditingController yieldController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Harvest / Butcher'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Record harvest information for kit ${kit.id}?'),
            const SizedBox(height: 16),
            TextField(
              controller: yieldController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: FormatUtils.weightLabel('Dressed Weight'),
                hintText: '0.0',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);

              final litterIndex = litters.indexWhere((l) => l.id == litter.id);
              if (litterIndex != -1) {
                final currentLitter = litters[litterIndex];
                final kitsList = _getOrGenerateLitterKits(currentLitter);
                final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
                bool updated = false;
                final updatedKits = kitsList.map((k) {
                  final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
                  final bool isExactId = k.id == kit.id;
                  final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
                      (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
                      kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
                  if ((isExactId || isNumericMatch) && !updated) {
                    updated = true;
                    return k.copyWith(
                      status: 'Butchered',
                      details: 'Yield ${yieldController.text}${FormatUtils.weightUnit}',
                    );
                  }
                  return k;
                }).toList();

                final updatedLitter = currentLitter.copyWith(kits: updatedKits);
                await _db.updateLitter(updatedLitter);
                await _refreshLitters();
              }

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
            duration: const Duration(milliseconds: 800),
                    content: Text('Kit harvest recorded'),
                    backgroundColor: appSurface(0xFF7B6BA0),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            },
            style: TextButton.styleFrom(foregroundColor: appColor(0xFF7B6BA0)),
            child: const Text('Record'),
          ),
        ],
      ),
    );
  }

  void _quarantineKit(Litter litter, Kit kit) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Quarantine Kit'),
        content: Text('Move kit ${kit.id} to quarantine?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);

              final litterIndex = litters.indexWhere((l) => l.id == litter.id);
              if (litterIndex != -1) {
                final currentLitter = litters[litterIndex];
                final kitsList = _getOrGenerateLitterKits(currentLitter);
                final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
                bool updated = false;
                final updatedKits = kitsList.map((k) {
                  final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
                  final bool isExactId = k.id == kit.id;
                  final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
                      (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
                      kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
                  if ((isExactId || isNumericMatch) && !updated) {
                    updated = true;
                    return k.copyWith(status: 'Quarantine');
                  }
                  return k;
                }).toList();

                final updatedLitter = currentLitter.copyWith(kits: updatedKits);
                await _db.updateLitter(updatedLitter);
                await _refreshLitters();
              }

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
            duration: const Duration(milliseconds: 800),
                    content: Text('Kit moved to quarantine'),
                    backgroundColor: appSurface(0xFFD97706),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            },
            child: const Text('Quarantine'),
          ),
        ],
      ),
    );
  }

  void _showEditKitDetails(Litter litter, Kit kit) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => EditKitDetailsScreen(
          litter: litter,
          kit: kit,
          onSaved: () => _refreshLitters(),
        ),
        fullscreenDialog: true,
      ),
    );
  }

  void _logKitWeight(Litter litter, Kit kit) {
    int initialLbs = 0;
    double initialOz = 0;
    if (kit.weight > 0) {
      initialLbs = kit.weight.floor();
      initialOz = (kit.weight - initialLbs) * 16.0;
    }
    final TextEditingController lbsController = TextEditingController(
      text: initialLbs > 0 ? initialLbs.toString() : '',
    );
    final TextEditingController ozController = TextEditingController(
      text: initialOz > 0.01 ? initialOz.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '') : '',
    );
    DateTime selectedDate = DateTime.now();
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          decoration: BoxDecoration(
            color: kAppCardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1. Top Header matching Log Birth purple theme
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
                decoration: BoxDecoration(
                  color: appSurface(0xFFE6BEFE),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Log Weight',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: appColor(0xFF2C2C2E),
                        letterSpacing: 0.3,
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: kAppCardWhite.withOpacity(0.6),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.close_rounded, color: appColor(0xFF2C2C2E), size: 20),
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Form Content
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Kit Summary Info Box
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: appSurface(0xFFF7F2FA),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: appSurface(0xFFE8DFFA)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Kit ${_getKitDisplayTag(litter, kit)}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF4A3E6D),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${kit.sex == 'M' ? 'Buck' : (kit.sex == 'F' ? 'Doe' : 'Unknown')} • ${kit.color.isNotEmpty ? kit.color : 'Unknown'} • ${kit.weight} ${FormatUtils.weightUnit}',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: appColor(0xFF787774),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Date of Entry with Calendar Picker
                    Text(
                      'Date of entry',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: appColor(0xFF4F4F56),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: selectedDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime.now().add(const Duration(days: 365)),
                          builder: (context, child) {
                            if (isAppDark) return child!;
        return Theme(
                              data: Theme.of(context).copyWith(
                                colorScheme: ColorScheme.light(
                                  primary: appColor(0xFF7B6BA0),
                                  onPrimary: Colors.white,
                                  surface: Colors.white,
                                  onSurface: appColor(0xFF2C2C2E),
                                ),
                              ),
                              child: child!,
                            );
                          },
                        );
                        if (picked != null) {
                          setModalState(() => selectedDate = picked);
                        }
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                        decoration: BoxDecoration(
                          color: kAppCardWhite,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: appSurface(0xFFC7C7CC)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              FormatUtils.formatDate(selectedDate),
                              style: TextStyle(
                                fontSize: 16,
                                color: appColor(0xFF2C2C2E),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Icon(
                              Icons.calendar_today_outlined,
                              size: 20,
                              color: appColor(0xFF7B6BA0),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Weight Label
                    Text(
                      'Weight',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: appColor(0xFF4F4F56),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 6),

                    // Side-by-side lbs and oz fields
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: lbsController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: false),
                            textAlignVertical: TextAlignVertical.center,
                            decoration: InputDecoration(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              suffixIcon: Padding(
                                padding: EdgeInsets.only(right: 14),
                                child: Center(
                                  widthFactor: 1.0,
                                  child: Text(
                                    'lbs',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: appColor(0xFF8E8E93),
                                    ),
                                  ),
                                ),
                              ),
                              suffixIconConstraints: const BoxConstraints(minHeight: 0, minWidth: 0),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: appSurface(0xFF7B6BA0),
                                  width: 1.5,
                                ),
                              ),
                              filled: true,
                              fillColor: kAppCardWhite,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: ozController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            textAlignVertical: TextAlignVertical.center,
                            decoration: InputDecoration(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              suffixIcon: Padding(
                                padding: EdgeInsets.only(right: 14),
                                child: Center(
                                  widthFactor: 1.0,
                                  child: Text(
                                    'oz',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: appColor(0xFF8E8E93),
                                    ),
                                  ),
                                ),
                              ),
                              suffixIconConstraints: const BoxConstraints(minHeight: 0, minWidth: 0),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: appSurface(0xFF7B6BA0),
                                  width: 1.5,
                                ),
                              ),
                              filled: true,
                              fillColor: kAppCardWhite,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // Full-width Soft Lilac Save Button
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: isSaving
                            ? null
                            : () async {
                                setModalState(() => isSaving = true);
                                final double lbsVal = double.tryParse(lbsController.text.trim()) ?? 0.0;
                                final double ozVal = double.tryParse(ozController.text.trim()) ?? 0.0;
                                final double weightVal = lbsVal + (ozVal / 16.0);

                                final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                                if (litterIndex != -1) {
                                  final currentLitter = litters[litterIndex];
                                  List<Kit> kitsList = _getOrGenerateLitterKits(currentLitter);

                                  final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
                                  bool updated = false;
                                  final updatedKits = kitsList.map((k) {
                                    final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
                                    final bool isExactId = k.id == kit.id;
                                    final bool isNumericMatch = (k.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(k.id)) &&
                                        (kit.id.startsWith('K-') || RegExp(r'^\d+$').hasMatch(kit.id)) &&
                                        kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
                                    if ((isExactId || isNumericMatch) && !updated) {
                                      updated = true;
                                      return k.copyWith(
                                        weight: weightVal,
                                      );
                                    }
                                    return k;
                                  }).toList();

                                  final updatedLitter = currentLitter.copyWith(kits: updatedKits);
                                  await _db.updateLitter(updatedLitter);
                                  await _db.syncFosterKitEdit(litter.id, kit.copyWith(weight: weightVal));
                                  await _refreshLitters();
                                }

                                if (mounted) {
                                  Navigator.pop(context);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
            duration: const Duration(milliseconds: 800),
                                      content: Text('Weight updated'),
                                      backgroundColor: appSurface(0xFF7B6BA0),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: appSurface(0xFFE2BFFB),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: isSaving
                            ? SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: appColor(0xFF4A3E6D),
                                ),
                              )
                            : Text(
                                'Save Weight',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: appColor(0xFF4A3E6D),
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showFosterKitDialog(Litter litter, Kit kit) {
    String? selectedLitterId;
    final fosterLitters = litters.where((l) =>
      l.id != litter.id &&
      l.doeId != litter.doeId &&
      l.status.toLowerCase() == 'nursing' &&
      l.status.toLowerCase() != 'archived' &&
      l.status.toLowerCase() != 'weaned'
    ).toList();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.88,
            ),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top Header matching Consistency.jpg
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFEADBEE),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Foster Kit - ${_getKitDisplayTag(litter, kit)}',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: appColor(0xFF4A3E6D),
                          letterSpacing: 0.3,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: kAppCardWhite.withOpacity(0.6),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.close_rounded, color: appColor(0xFF4A3E6D), size: 20),
                        ),
                      ),
                    ],
                  ),
                ),

                Flexible(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Kit Summary Info Box
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: appSurface(0xFFF7F2FA),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: appSurface(0xFFE8DFFA)),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: kLilacWash,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: kLilacLight),
                                ),
                                child: Text(
                                  _getKitDisplayTag(litter, kit),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: kLilacText,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          kit.color.isNotEmpty ? kit.color : 'Unknown',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: appColor(0xFF37352F),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Icon(
                                          kit.sex == 'M'
                                              ? PhosphorIcons.genderMale(PhosphorIconsStyle.bold)
                                              : (kit.sex == 'F'
                                                  ? PhosphorIcons.genderFemale(PhosphorIconsStyle.bold)
                                                  : PhosphorIcons.genderIntersex(PhosphorIconsStyle.bold)),
                                          size: 15,
                                          color: kit.sex == 'M'
                                              ? kBlueDeep
                                              : (kit.sex == 'F' ? kPinkDeep : kLilacDeep),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Birth Mother: ${_getRabbitFullName(litter.doeId, litter.dam)}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: appColor(0xFF7B6BA0),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),

                        // Section Header
                        Text(
                          'SELECT NURSING FOSTER MOTHER',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: appColor(0xFF4F4F56),
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 8),

                        if (fosterLitters.isEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: appSurface(0xFFF7F2FA),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: appSurface(0xFFE8DFFA)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.info_outline_rounded, color: appColor(0xFF7B6BA0), size: 22),
                                SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'No active nursing litters found to foster with.',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: appColor(0xFF4F4F56),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else ...[
                          DropdownButtonFormField<String>(
                            value: selectedLitterId,
                            isExpanded: true,
                            hint: Text(
                              'Select Foster Doe / Litter',
                              style: TextStyle(color: appColor(0xFF8E8E93), fontSize: 14),
                            ),
                            icon: Icon(Icons.keyboard_arrow_down_rounded, color: appColor(0xFF7B6BA0)),
                            dropdownColor: kAppCardWhite,
                            items: fosterLitters.map((l) {
                              final fosterDoeName = _getRabbitFullName(l.doeId, l.doeName.isNotEmpty ? l.doeName : l.dam);
                              final shortLitterId = l.id.length > 6 ? l.id.substring(l.id.length - 4) : l.id;
                              final nursingKitsCount = l.kits.where((k) =>
                                  k.status.toLowerCase() == 'nursing' ||
                                  (!k.isArchived && k.status != 'Dead' && k.status != 'Died')).length;
                              return DropdownMenuItem(
                                value: l.id,
                                child: Text(
                                  '$fosterDoeName (Litter #$shortLitterId • $nursingKitsCount kits)',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: appColor(0xFF37352F),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }).toList(),
                            onChanged: (val) => setModalState(() => selectedLitterId = val),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: kAppCardWhite,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFFC7C7CC), width: 1.2),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.8),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Note Banner
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: appSurface(0xFFF7F2FA),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: appSurface(0xFFE8DFFA)),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.info_outline_rounded, size: 16, color: appColor(0xFF7B6BA0)),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'This will transfer the kit to the surrogate doe with a note indicating its birth dam.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: appColor(0xFF555555),
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                ),

                // Bottom Foster Button
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: (selectedLitterId == null || fosterLitters.isEmpty)
                          ? null
                          : () async {
                              Navigator.pop(context);
                              final target = fosterLitters.firstWhere((l) => l.id == selectedLitterId);
                              await _handleFosterKits(litter, target, [kit.id]);
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: appSurface(0xFFE2BFFB),
                        foregroundColor: appColor(0xFF4A3E6D),
                        disabledBackgroundColor: appSurface(0xFFF2EAF9),
                        disabledForegroundColor: appColor(0xFFB3A7C2),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: (selectedLitterId == null || fosterLitters.isEmpty)
                                ? appSurface(0xFFE8DFFA)
                                : appSurface(0xFFC9A2EC),
                            width: 1.2,
                          ),
                        ),
                      ),
                      child: const Text(
                        'Foster Kit',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showFosterKitsModal(BuildContext context, Litter sourceLitter) async {
    final allLitters = await _db.getLitters();
    final candidates = allLitters.where((l) =>
      l.id != sourceLitter.id &&
      l.doeId != sourceLitter.doeId &&
      l.status.toLowerCase() == 'nursing' &&
      l.status.toLowerCase() != 'archived' &&
      l.status.toLowerCase() != 'weaned'
    ).toList();

    final aliveKits = sourceLitter.kits.where((k) =>
      !k.isArchived &&
      k.status.toLowerCase() != 'fostered' &&
      k.status.toLowerCase() != 'dead' &&
      k.status.toLowerCase() != 'died'
    ).toList();

    if (aliveKits.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('No active kits to foster in this litter'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: appSurface(0xFF7B6BA0),
          ),
        );
      }
      return;
    }

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: kAppCardWhite,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        Litter? selectedTarget;
        final Set<String> selectedKitIds = {};

        return StatefulBuilder(builder: (ctx, setModalState) {
          return SafeArea(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.85,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(color: appSurface(0xFFE0E0E0), borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Foster Kits', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: appColor(0xFF2C2C2E))),
                      IconButton(
                        icon: const Icon(Icons.close, size: 22),
                        onPressed: () => Navigator.pop(ctx),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'SELECT KITS TO FOSTER',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: appColor(0xFF787880), letterSpacing: 0.5),
                      ),
                      TextButton(
                        onPressed: () {
                          setModalState(() {
                            if (selectedKitIds.length == aliveKits.length) {
                              selectedKitIds.clear();
                            } else {
                              selectedKitIds.addAll(aliveKits.map((k) => k.id));
                            }
                          });
                        },
                        style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(50, 24)),
                        child: Text(
                          selectedKitIds.length == aliveKits.length ? 'Deselect All' : 'Select All (${aliveKits.length})',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: appColor(0xFF7B6BA0)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ...aliveKits.map((kit) {
                            final numericPart = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
                            final kitLabel = 'K-${numericPart.isEmpty ? (sourceLitter.kits.indexOf(kit) + 1) : numericPart}';
                            final isChecked = selectedKitIds.contains(kit.id);
                            return CheckboxListTile(
                              value: isChecked,
                              contentPadding: EdgeInsets.zero,
                              activeColor: appColor(0xFF7B6BA0),
                              onChanged: (v) => setModalState(() {
                                if (v == true) {
                                  selectedKitIds.add(kit.id);
                                } else {
                                  selectedKitIds.remove(kit.id);
                                }
                              }),
                              title: Text(
                                '$kitLabel • ${kit.color.isNotEmpty ? kit.color : 'Unknown'} (${kit.sex})',
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                              ),
                              subtitle: kit.weight > 0 ? Text('Weight: ${kit.weight}g', style: const TextStyle(fontSize: 11)) : null,
                              controlAffinity: ListTileControlAffinity.leading,
                              dense: true,
                            );
                          }),
                          const SizedBox(height: 16),
                          Text(
                            'FOSTER INTO (SURROGATE DOE)',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: appColor(0xFF787880), letterSpacing: 0.5),
                          ),
                          const SizedBox(height: 8),
                          if (candidates.isEmpty)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(color: appSurface(0xFFFFF3CD), borderRadius: BorderRadius.circular(12)),
                              child: Text('No other active nursing litters available to foster into.', style: TextStyle(color: appColor(0xFF856404), fontSize: 13)),
                            )
                          else
                            ...candidates.map((targetLitter) {
                              final doeName = targetLitter.doeName.isNotEmpty ? targetLitter.doeName : targetLitter.dam;
                              final shortLitterId = targetLitter.id.length > 6 ? targetLitter.id.substring(targetLitter.id.length - 4) : targetLitter.id;
                              final count = targetLitter.kits.where((k) => k.status.toLowerCase() == 'nursing' || (!k.isArchived && k.status != 'Dead' && k.status != 'Died')).length;
                              return RadioListTile<Litter>(
                                value: targetLitter,
                                groupValue: selectedTarget,
                                contentPadding: EdgeInsets.zero,
                                activeColor: appColor(0xFF7B6BA0),
                                onChanged: (v) => setModalState(() => selectedTarget = v),
                                title: Text(doeName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                                subtitle: Text('Litter #$shortLitterId • $count active kits', style: TextStyle(fontSize: 12, color: appColor(0xFF787880))),
                                dense: true,
                              );
                            }),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: (selectedKitIds.isNotEmpty && selectedTarget != null)
                          ? () async {
                              Navigator.pop(ctx);
                              await _handleFosterKits(sourceLitter, selectedTarget!, selectedKitIds.toList());
                            }
                          : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: appSurface(0xFF7B6BA0),
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(
                        selectedKitIds.isEmpty
                            ? 'Select Kits to Foster'
                            : (selectedTarget == null
                                ? 'Select Target Doe'
                                : 'Foster ${selectedKitIds.length} Kit${selectedKitIds.length > 1 ? 's' : ''}'),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
        });
      },
    );
  }

  Future<void> _handleFosterKits(Litter source, Litter target, List<String> kitIds) async {
    try {
      final sourceDamName = source.doeName.isNotEmpty ? source.doeName : source.dam;
      final targetDoeName = target.doeName.isNotEmpty ? target.doeName : target.dam;

      final sourceKits = _getOrGenerateLitterKits(source);
      final targetKits = _getOrGenerateLitterKits(target);

      // Mark moved kits with foster note and structured ID
      final List<Kit> kitsToMove = [];
      for (final k in sourceKits.where((k) => kitIds.contains(k.id))) {
        final existingNote = k.details ?? '';
        final newDetails = existingNote.contains('Fostered from')
            ? existingNote
            : 'Fostered from $sourceDamName';
        kitsToMove.add(k.copyWith(
          id: 'foster_${source.id}_${k.id}',
          status: 'Nursing',
          details: newDetails,
        ));
      }

      // Mark source kits as Fostered
      final updatedSourceKits = sourceKits.map((k) {
        if (kitIds.contains(k.id)) {
          return k.copyWith(status: 'Fostered', details: 'Fostered to $targetDoeName');
        }
        return k;
      }).toList();

      // Add kits to target litter
      final updatedTargetKits = [...targetKits, ...kitsToMove];

      // Update source litter: Fostered kits are still alive! Born is totalKits, aliveKits is all living kits
      final sourceAliveCount = updatedSourceKits.where((k) {
        final s = k.status.toLowerCase().trim();
        return !k.isArchived &&
            s != 'dead' &&
            s != 'died' &&
            s != 'deceased' &&
            s != 'cull' &&
            s != 'culled' &&
            s != 'sold' &&
            s != 'butchered';
      }).length;

      final updatedSourceLitter = source.copyWith(
        kits: updatedSourceKits,
        aliveKits: sourceAliveCount,
        status: source.status.toLowerCase() == 'weaned' ? 'Weaned' : 'Nursing',
      );
      await _db.updateLitter(updatedSourceLitter);

      // Update target litter:
      // USER RULE: "FOSTERING MOTHER's ALIVE should NOT increase by 1"
      final targetOwnAliveCount = updatedTargetKits.where((k) {
        final s = k.status.toLowerCase().trim();
        final bool isFosteredIn = k.id.startsWith('foster_') ||
            k.id.startsWith('F-') ||
            (k.details != null && k.details!.toLowerCase().contains('fostered from'));
        return !k.isArchived &&
            s != 'dead' &&
            s != 'died' &&
            s != 'deceased' &&
            s != 'cull' &&
            s != 'culled' &&
            s != 'sold' &&
            s != 'butchered' &&
            !isFosteredIn;
      }).length;

      final updatedTargetLitter = target.copyWith(
        kits: updatedTargetKits,
        aliveKits: targetOwnAliveCount,
      );
      await _db.updateLitter(updatedTargetLitter);

      // Check if source doe has remaining active nursing kits in her own cage; if not, change doe status to OPEN
      await _db.checkAndUpdateDoeStatusIfLitterEmpty(source.doeId);

      await _refreshLitters();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('${kitsToMove.length} kit${kitsToMove.length > 1 ? 's' : ''} fostered to $targetDoeName'),
            backgroundColor: appSurface(0xFF7B6BA0),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('Error fostering kits: $e'),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showDeleteKitConfirm(Litter litter, Kit kit) async {
    final kitTag = _getKitDisplayTag(litter, kit);
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Delete Kit',
      content:
          'Are you sure you want to delete kit $kitTag? This will permanently remove this kit from Litter ${litter.id}.',
      cancelText: 'Cancel',
      confirmText: 'Delete',
      isDestructive: true,
    );

    if (confirmed == true) {
      await _deleteKit(litter, kit);
    }
  }

  Future<void> _deleteKit(Litter litter, Kit kit) async {
    try {
      final kitTag = _getKitDisplayTag(litter, kit);
      final currentKits = _getOrGenerateLitterKits(litter);
      final targetId = kit.id.trim().toLowerCase();
      final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
      bool deleted = false;
      final updatedKits = <Kit>[];
      for (final k in currentKits) {
        final kId = k.id.trim().toLowerCase();
        final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
        final bool isExactId = kId == targetId;
        final bool isNumericMatch = (kId.startsWith('k-') || RegExp(r'^\d+$').hasMatch(kId)) &&
            (targetId.startsWith('k-') || RegExp(r'^\d+$').hasMatch(targetId)) &&
            kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
        if ((isExactId || isNumericMatch) && !deleted) {
          deleted = true;
          continue;
        }
        updatedKits.add(k);
      }
      final int currentTotal = litter.totalKits ?? currentKits.length;
      final int newTotal = currentTotal > 0 ? currentTotal - 1 : 0;
      final int newAlive = updatedKits.where((k) {
        final s = k.status.toLowerCase().trim();
        return !k.isArchived &&
            s != 'dead' &&
            s != 'died' &&
            s != 'deceased' &&
            s != 'sold' &&
            s != 'butchered' &&
            s != 'cull' &&
            s != 'culled' &&
            s != 'fostered';
      }).length;

      final updatedLitter = litter.copyWith(
        kits: updatedKits,
        totalKits: newTotal,
        aliveKits: newAlive,
      );

      await _db.updateLitter(updatedLitter);
      await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
      await _refreshLitters();

      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('Kit $kitTag deleted'),
            backgroundColor: appSurface(0xFF7B6BA0),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _markKitAsCulled(Litter litter, Kit kit) {
    final TextEditingController reasonController = TextEditingController();
    final kitTag = _getKitDisplayTag(litter, kit);
    DateTime selectedDate = DateTime.now();

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => BrightPurpleDialog(
          title: 'Cull Kit',
          textAlign: TextAlign.start,
          contentWidget: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Are you sure you want to mark Kit $kitTag as culled?',
                style: TextStyle(fontSize: 15, color: appColor(0xFF3A3A3C), height: 1.4),
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: selectedDate,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null) {
                    setDialogState(() => selectedDate = picked);
                  }
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: kLilacLight),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.calendar_today, size: 16, color: kLilacDeep),
                      const SizedBox(width: 10),
                      Text(
                        'Date: ${FormatUtils.formatDate(selectedDate)}',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: appColor(0xFF3A3A3C)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonController,
                decoration: InputDecoration(
                  hintText: 'Reason (optional)',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: kLilacLight),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: kLilacDeep, width: 1.8),
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
            ],
          ),
          cancelText: 'Cancel',
          confirmText: 'Confirm',
          isDestructive: true,
          onConfirm: () async {
            Navigator.pop(context);

            final litterIndex = litters.indexWhere((l) => l.id == litter.id);
            if (litterIndex != -1) {
              final currentLitter = litters[litterIndex];
              final kitsList = _getOrGenerateLitterKits(currentLitter);
              final targetId = kit.id.trim().toLowerCase();
              final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
              bool updated = false;
              final dateStr = FormatUtils.formatDate(selectedDate);
              final updatedKits = kitsList.map((k) {
                final kId = k.id.trim().toLowerCase();
                final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
                final bool isExactId = kId == targetId;
                final bool isNumericMatch = (kId.startsWith('k-') || RegExp(r'^\d+$').hasMatch(kId)) &&
                    (targetId.startsWith('k-') || RegExp(r'^\d+$').hasMatch(targetId)) &&
                    kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
                if ((isExactId || isNumericMatch) && !updated) {
                  updated = true;
                  final bool wasPeanut = _isPeanutKit(currentLitter, k);
                  final String reasonText = reasonController.text.trim();
                  String newDetails;
                  if (wasPeanut) {
                    newDetails = reasonText.isNotEmpty
                        ? 'Peanut • $reasonText ($dateStr)'
                        : 'Peanut ($dateStr)';
                  } else {
                    newDetails = reasonText.isNotEmpty
                        ? '$reasonText ($dateStr)'
                        : 'Culled ($dateStr)';
                  }
                  return k.copyWith(
                    status: 'Cull',
                    details: newDetails,
                  );
                }
                return k;
              }).toList();

            final int newAlive = updatedKits.where((k) {
              final s = k.status.toLowerCase().trim();
              return !k.isArchived &&
                  s != 'dead' &&
                  s != 'died' &&
                  s != 'deceased' &&
                  s != 'sold' &&
                  s != 'butchered' &&
                  s != 'cull' &&
                  s != 'culled' &&
                  s != 'fostered';
            }).length;

            final int deadCount = updatedKits.where((k) {
              final s = k.status.toLowerCase().trim();
              return s == 'dead' || s == 'died' || s == 'deceased' || s == 'cull' || s == 'culled';
            }).length;

            final bool hasActiveNestKit = updatedKits.any((k) {
              final st = k.status.toLowerCase().trim();
              final details = (k.details ?? '').toLowerCase();
              final bool isTerminal = st == 'dead' ||
                  st == 'died' ||
                  st == 'deceased' ||
                  st == 'sold' ||
                  st == 'butchered' ||
                  st == 'cull' ||
                  st == 'culled';
              final bool isIndependent = st.contains('grow') ||
                  st == 'promoted' ||
                  st == 'herd' ||
                  st == 'added to herd' ||
                  details.contains('grow-out') ||
                  details.contains('grow out');
              final bool isFosteredOut = st == 'fostered' || details.contains('fostered to');
              return !k.isArchived && !isTerminal && !isIndependent && !isFosteredOut;
            });

            final updatedLitter = currentLitter.copyWith(
              kits: updatedKits,
              aliveKits: newAlive,
              deadKits: deadCount,
              status: !hasActiveNestKit ? 'archived' : currentLitter.status,
            );

            await _db.updateLitter(updatedLitter);
            await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
            await _refreshLitters();
          }

          if (mounted) {
            ScaffoldMessenger.of(context).clearSnackBars();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
            duration: const Duration(milliseconds: 800),
                content: Text('Kit $kitTag marked as culled'),
                backgroundColor: appSurface(0xFF7B6BA0),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        },
      ),
    ),
    );
  }

  void _markKitAsDied(Litter litter, Kit kit) {
    final TextEditingController reasonController = TextEditingController();
    final kitTag = _getKitDisplayTag(litter, kit);
    DateTime selectedDate = DateTime.now();
    final bool isPeanutKit = (kit.details ?? '').toLowerCase().contains('peanut');

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => BrightPurpleDialog(
          title: 'Mark as Died',
          textAlign: TextAlign.start,
          contentWidget: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isPeanutKit ? 'Peanut Kit $kitTag died on:' : 'Record cause of death for Kit $kitTag:',
                style: TextStyle(fontSize: 15, color: appColor(0xFF3A3A3C), height: 1.4),
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: selectedDate,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null) {
                    setDialogState(() => selectedDate = picked);
                  }
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: kLilacLight),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.calendar_today, size: 16, color: kLilacDeep),
                      const SizedBox(width: 10),
                      Text(
                        'Date: ${FormatUtils.formatDate(selectedDate)}',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: appColor(0xFF3A3A3C)),
                      ),
                    ],
                  ),
                ),
              ),
              if (!isPeanutKit) const SizedBox(height: 12),
              if (!isPeanutKit)
              TextField(
                controller: reasonController,
                decoration: InputDecoration(
                  hintText: 'Cause of death (optional)',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: kLilacLight),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: kLilacDeep, width: 1.8),
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
            ],
          ),
          cancelText: 'Cancel',
          confirmText: 'Confirm',
          isDestructive: true,
          onConfirm: () async {
            Navigator.pop(context);

            final litterIndex = litters.indexWhere((l) => l.id == litter.id);
            if (litterIndex != -1) {
              final currentLitter = litters[litterIndex];
              final kitsList = _getOrGenerateLitterKits(currentLitter);
              final targetId = kit.id.trim().toLowerCase();
              final targetNum = kit.id.replaceAll(RegExp(r'[^0-9]'), '');
              bool updated = false;
              final dateStr = FormatUtils.formatDate(selectedDate);
              final updatedKits = kitsList.map((k) {
                final kId = k.id.trim().toLowerCase();
                final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
                final bool isExactId = kId == targetId;
                final bool isNumericMatch = (kId.startsWith('k-') || RegExp(r'^\d+$').hasMatch(kId)) &&
                    (targetId.startsWith('k-') || RegExp(r'^\d+$').hasMatch(targetId)) &&
                    kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
                if ((isExactId || isNumericMatch) && !updated) {
                  updated = true;
                  final bool wasPeanut = _isPeanutKit(currentLitter, k);
                  final String reasonText = reasonController.text.trim();
                  String newDetails;
                  if (wasPeanut) {
                    // Peanuts: record only the date of death
                    newDetails = 'Peanut ($dateStr)';
                  } else {
                    newDetails = reasonText.isNotEmpty ? '$reasonText ($dateStr)' : 'Deceased ($dateStr)';
                  }
                  return k.copyWith(
                    status: 'Dead',
                    details: newDetails,
                  );
                }
                return k;
              }).toList();

            final int newAlive = updatedKits.where((k) {
              final s = k.status.toLowerCase().trim();
              return !k.isArchived &&
                  s != 'dead' &&
                  s != 'died' &&
                  s != 'deceased' &&
                  s != 'sold' &&
                  s != 'butchered' &&
                  s != 'cull' &&
                  s != 'culled' &&
                  s != 'fostered';
            }).length;

            final int deadCount = updatedKits.where((k) {
              final s = k.status.toLowerCase().trim();
              return s == 'dead' || s == 'died' || s == 'deceased' || s == 'cull' || s == 'culled';
            }).length;

            final bool hasActiveNestKit = updatedKits.any((k) {
              final st = k.status.toLowerCase().trim();
              final details = (k.details ?? '').toLowerCase();
              final bool isTerminal = st == 'dead' ||
                  st == 'died' ||
                  st == 'deceased' ||
                  st == 'sold' ||
                  st == 'butchered' ||
                  st == 'cull' ||
                  st == 'culled';
              final bool isIndependent = st.contains('grow') ||
                  st == 'promoted' ||
                  st == 'herd' ||
                  st == 'added to herd' ||
                  details.contains('grow-out') ||
                  details.contains('grow out');
              final bool isFosteredOut = st == 'fostered' || details.contains('fostered to');
              return !k.isArchived && !isTerminal && !isIndependent && !isFosteredOut;
            });

            final updatedLitter = currentLitter.copyWith(
              kits: updatedKits,
              aliveKits: newAlive,
              deadKits: deadCount,
              status: !hasActiveNestKit ? 'archived' : currentLitter.status,
            );

            await _db.updateLitter(updatedLitter);
            await _db.checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
            await _refreshLitters();
          }

          if (mounted) {
            ScaffoldMessenger.of(context).clearSnackBars();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
            duration: const Duration(milliseconds: 800),
                content: Text('Kit $kitTag marked as died'),
                backgroundColor: appSurface(0xFF7B6BA0),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        },
      ),
    ),
    );
  }

  Widget _buildKitActionOption({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: color,
            ),
            const SizedBox(width: 16),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: color == appColor(0xFFD44C47) ? color : appColor(0xFF37352F),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionOption({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: color,
            ),
            const SizedBox(width: 16),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: color == appColor(0xFFD44C47) ? color : appColor(0xFF37352F),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showWeanLitterDialog(Litter litter) {
    // Get only nursing kits (eligible for weaning)
    final nursingKits = litter.kits.where((k) => k.status == 'Nursing').toList();
    // Track which kits are selected for weaning (all selected by default)
    Set<String> selectedKitIds = nursingKits.map((k) => k.id).toSet();
    bool weanAll = true;
    DateTime selectedDate = DateTime.now();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          height: MediaQuery.of(context).size.height * 0.85,
          decoration: BoxDecoration(
            color: kAppCardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Wean Litter',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Litter info card
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: appSurface(0xFFF7F7F5),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Litter ${litter.id}',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${litter.dam} × ${litter.sire}',
                              style: TextStyle(
                                fontSize: 14,
                                color: appColor(0xFF787774),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Born: ${_formatDate(litter.dob)}',
                              style: TextStyle(
                                fontSize: 13,
                                color: appColor(0xFF787774),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Wean mode toggle
                      Text(
                        'WEAN MODE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: appColor(0xFF787774),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setModalState(() {
                                weanAll = true;
                                selectedKitIds = nursingKits.map((k) => k.id).toSet();
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                decoration: BoxDecoration(
                                  color: weanAll ? appSurface(0xFFF0ECFE) : kAppCardWhite,
                                  border: Border.all(
                                    color: weanAll ? appSurface(0xFF7B6BA0) : appSurface(0xFFE9E9E7),
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Center(
                                  child: Text(
                                    'Wean All (${nursingKits.length})',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: weanAll ? appColor(0xFF7B6BA0) : appColor(0xFF787774),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setModalState(() {
                                weanAll = false;
                                selectedKitIds.clear();
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                decoration: BoxDecoration(
                                  color: !weanAll ? appSurface(0xFFF0ECFE) : kAppCardWhite,
                                  border: Border.all(
                                    color: !weanAll ? appSurface(0xFF7B6BA0) : appSurface(0xFFE9E9E7),
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Center(
                                  child: Text(
                                    'Select Kits',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: !weanAll ? appColor(0xFF7B6BA0) : appColor(0xFF787774),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Kit selection list (only shown in Select Kits mode)
                      if (!weanAll) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'SELECT KITS TO WEAN (${selectedKitIds.length}/${nursingKits.length})',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: appColor(0xFF787774),
                                letterSpacing: 0.5,
                              ),
                            ),
                            GestureDetector(
                              onTap: () => setModalState(() {
                                if (selectedKitIds.length == nursingKits.length) {
                                  selectedKitIds.clear();
                                } else {
                                  selectedKitIds = nursingKits.map((k) => k.id).toSet();
                                }
                              }),
                              child: Text(
                                selectedKitIds.length == nursingKits.length ? 'Deselect All' : 'Select All',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: appColor(0xFF7B6BA0),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: appSurface(0xFFE9E9E7)),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            children: nursingKits.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final kit = entry.value;
                              final isSelected = selectedKitIds.contains(kit.id);
                              return InkWell(
                                onTap: () => setModalState(() {
                                  if (isSelected) {
                                    selectedKitIds.remove(kit.id);
                                  } else {
                                    selectedKitIds.add(kit.id);
                                  }
                                }),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: isSelected ? appSurface(0xFFFDF3E8) : Colors.white,
                                    border: idx < nursingKits.length - 1 ? Border(bottom: BorderSide(color: appSurface(0xFFF0F0EE))) : null,
                                    borderRadius: idx == 0
                                        ? const BorderRadius.vertical(top: Radius.circular(10))
                                        : idx == nursingKits.length - 1
                                            ? const BorderRadius.vertical(bottom: Radius.circular(10))
                                            : null,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 20,
                                        height: 20,
                                        decoration: BoxDecoration(
                                          color: isSelected ? appSurface(0xFF7B6BA0) : Colors.transparent,
                                          border: Border.all(
                                            color: isSelected ? appSurface(0xFF7B6BA0) : appSurface(0xFF9B9A97),
                                            width: 1.5,
                                          ),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: isSelected ? const Icon(Icons.check, size: 14, color: Colors.white) : null,
                                      ),
                                      const SizedBox(width: 12),
                                      // Kit avatar
                                      Container(
                                        width: 32,
                                        height: 32,
                                        decoration: BoxDecoration(
                                          color: kit.sex == 'M'
                                              ? appSurface(0xFFEBF8FF)
                                              : kit.sex == 'F'
                                                  ? appSurface(0xFFFFF0F5)
                                                  : appSurface(0xFFF7F7F5),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Center(
                                          child: Icon(
                                            Icons.pets,
                                            size: 16,
                                            color: kit.sex == 'M'
                                                ? appColor(0xFF2E7BB5)
                                                : kit.sex == 'F'
                                                    ? appColor(0xFF9C6ADE)
                                                    : appColor(0xFF787774),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Kit ${_getKitDisplayTag(litter, kit)}',
                                              style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            Text(
                                              '${kit.sex == 'M' ? 'Male' : kit.sex == 'F' ? 'Female' : 'Unknown'} • ${kit.color} • ${kit.weight} ${FormatUtils.weightUnit}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: appColor(0xFF787774),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Wean date
                      Text(
                        'WEAN DATE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: appColor(0xFF787774),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: selectedDate,
                            firstDate: litter.dob,
                            lastDate: DateTime.now().add(const Duration(days: 365)),
                          );
                          if (picked != null) {
                            setModalState(() => selectedDate = picked);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: appSurface(0xFFE0E0E0)),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _formatDate(selectedDate),
                                style: const TextStyle(fontSize: 14),
                              ),
                              Icon(
                                Icons.calendar_today,
                                size: 18,
                                color: appColor(0xFF787774),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: appSurface(0xFFE0F2F1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              size: 16,
                              color: appColor(0xFF7B6BA0),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                weanAll ? 'All ${nursingKits.length} nursing kits will be moved to "Weaned" stage' : '${selectedKitIds.length} selected kit${selectedKitIds.length == 1 ? '' : 's'} will be moved to "Weaned" stage',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: appColor(0xFF7B6BA0),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: selectedKitIds.isEmpty
                        ? null
                        : () async {
                            Navigator.pop(context);

                            final index = litters.indexWhere((l) => l.id == litter.id);
                            if (index != -1) {
                              final updatedKits = litters[index].kits.map((k) {
                                // Only wean selected kits
                                if (selectedKitIds.contains(k.id) && k.status == 'Nursing') {
                                  return k.copyWith(status: 'Weaned');
                                }
                                return k;
                              }).toList();

                              final updatedLitter = litters[index].copyWith(
                                kits: updatedKits,
                                weanDate: selectedDate,
                              );

                              await _db.updateLitter(updatedLitter);
                              await _db.handleWeanFosteredKits(
                                weanedLitter: updatedLitter,
                                weanedKitIds: selectedKitIds.toList(),
                              );
                              await _refreshLitters();
                            }

                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('${selectedKitIds.length} kit${selectedKitIds.length == 1 ? '' : 's'} weaned successfully'),
                                  backgroundColor: appSurface(0xFF7B6BA0),
                                  behavior: SnackBarBehavior.floating,
                                  duration: const Duration(milliseconds: 800),
                                ),
                              );
                            }
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: appSurface(0xFF7B6BA0),
                      disabledBackgroundColor: appSurface(0xFFE9E9E7),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      weanAll ? 'Wean All Kits' : 'Wean ${selectedKitIds.length} Kit${selectedKitIds.length == 1 ? '' : 's'}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showHealthRecordDialog(Litter litter) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.7,
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Health Record',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TYPE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: appColor(0xFF787774),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: appSurface(0xFF7B6BA0),
                            width: 2,
                          ),
                        ),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'vaccination', child: Text('Vaccination')),
                        DropdownMenuItem(value: 'treatment', child: Text('Treatment')),
                        DropdownMenuItem(value: 'checkup', child: Text('Check-up')),
                        DropdownMenuItem(value: 'injury', child: Text('Injury')),
                        DropdownMenuItem(value: 'other', child: Text('Other')),
                      ],
                      onChanged: (value) {},
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'CONDITION / ISSUE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: appColor(0xFF787774),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Autocomplete<String>(
                      optionsBuilder: (textEditingValue) {
                        final issues = SettingsService.instance.healthIssues.map((i) => i['name'] ?? '').where((n) => n.isNotEmpty).toList();
                        if (textEditingValue.text.isEmpty) return issues;
                        return issues.where((i) => i.toLowerCase().contains(textEditingValue.text.toLowerCase()));
                      },
                      fieldViewBuilder: (ctx2, textController, focusNode, onSubmitted) {
                        return TextField(
                          controller: textController,
                          focusNode: focusNode,
                          decoration: InputDecoration(
                            hintText: 'e.g. Snuffles, Sore Hocks...',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: appSurface(0xFF7B6BA0),
                                width: 2,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'NOTES',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: appColor(0xFF787774),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      maxLines: 5,
                      decoration: InputDecoration(
                        hintText: 'Enter health notes...',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: appSurface(0xFF7B6BA0),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
            duration: const Duration(milliseconds: 800),
                        content: Text('Health record added'),
                        backgroundColor: appSurface(0xFF7B6BA0),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: appSurface(0xFF7B6BA0),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Save Record',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showBulkWeighDialog(Litter litter) {
    final TextEditingController totalWeightController = TextEditingController();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.65,
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Bulk Weigh',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: appSurface(0xFFF7F7F5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Kits Alive',
                            style: TextStyle(
                              fontSize: 14,
                              color: appColor(0xFF787774),
                            ),
                          ),
                          Text(
                            '${litter.aliveKits}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'TOTAL WEIGHT',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: appColor(0xFF787774),
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: totalWeightController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        hintText: FormatUtils.weightHint,
                        suffixText: FormatUtils.weightUnit,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: appSurface(0xFF7B6BA0),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: appSurface(0xFFE0F2F1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.calculate,
                            size: 16,
                            color: appColor(0xFF7B6BA0),
                          ),
                          SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Average per kit will be calculated automatically',
                              style: TextStyle(
                                fontSize: 12,
                                color: appColor(0xFF7B6BA0),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
            duration: const Duration(milliseconds: 800),
                        content: Text('Weight recorded successfully'),
                        backgroundColor: appSurface(0xFF7B6BA0),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: appSurface(0xFF7B6BA0),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Save Weight',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showMoveCageDialog(Litter litter) {
    String? selectedLocation = litter.location;
    String? selectedCage = litter.cage;
    List<String> availableCages = [];

    // Pre-populate available cages for current location
    for (var barn in _barns) {
      for (var row in barn.rows) {
        if (row.name == selectedLocation) {
          availableCages = List.from(row.cages);
          break;
        }
      }
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          height: MediaQuery.of(context).size.height * 0.7,
          decoration: BoxDecoration(
            color: kAppCardWhite,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(20),
            ),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Move Cage',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'LOCATION',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: appColor(0xFF787774),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: _barns.any((b) => b.rows.any((r) => r.name == selectedLocation)) ? selectedLocation : null,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: appSurface(0xFF7B6BA0),
                              width: 2,
                            ),
                          ),
                        ),
                        items: _barns
                            .expand((barn) => barn.rows.map((row) {
                                  return DropdownMenuItem<String>(
                                    value: row.name,
                                    child: Text('${row.name}  (${barn.name})'),
                                  );
                                }))
                            .toList(),
                        onChanged: (value) {
                          setModalState(() {
                            selectedLocation = value;
                            selectedCage = null;
                            availableCages = [];
                            for (var barn in _barns) {
                              for (var row in barn.rows) {
                                if (row.name == value) {
                                  availableCages = List.from(row.cages);
                                  break;
                                }
                              }
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'CAGE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: appColor(0xFF787774),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      availableCages.isNotEmpty
                          ? DropdownButtonFormField<String>(
                              value: availableCages.contains(selectedCage) ? selectedCage : null,
                              decoration: InputDecoration(
                                hintText: 'Select cage',
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: appSurface(0xFF7B6BA0),
                                    width: 2,
                                  ),
                                ),
                              ),
                              items: availableCages.map((cage) {
                                return DropdownMenuItem<String>(
                                  value: cage,
                                  child: Text(cage),
                                );
                              }).toList(),
                              onChanged: (value) {
                                setModalState(() => selectedCage = value);
                              },
                            )
                          : TextField(
                              controller: TextEditingController(text: selectedCage),
                              onChanged: (value) => selectedCage = value,
                              decoration: InputDecoration(
                                hintText: 'Enter cage number',
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: appSurface(0xFF7B6BA0),
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () async {
                      // ÃƒÂ¢Ã…â€œâ‚¬Â¦ ADD async
                      Navigator.pop(context);

                      final index = litters.indexWhere((l) => l.id == litter.id);
                      if (index != -1) {
                        final updatedLitter = litters[index].copyWith(
                          location: selectedLocation ?? litters[index].location,
                          cage: selectedCage ?? litters[index].cage,
                        );

                        await _db.updateLitter(updatedLitter);
                        // Sync cage into barn row
                        final loc = selectedLocation ?? litters[index].location;
                        final cg = selectedCage ?? litters[index].cage;
                        if (loc.isNotEmpty && cg.isNotEmpty) {
                          await _db.syncCageToBarn(loc, cg);
                        }
                        await _refreshLitters();
                      }

                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
            duration: const Duration(milliseconds: 800),
                            content: Text('Cage moved successfully'),
                            backgroundColor: appSurface(0xFF7B6BA0),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: appSurface(0xFF7B6BA0),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Move Litter',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _printCageCard(Litter litter) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
            duration: const Duration(milliseconds: 800),
        content: Text('ÃƒÂ°Ã…Â¸â‚¬â€œÂ¨ÃƒÂ¯Â¸Â Printing cage card...'),
        backgroundColor: appSurface(0xFF7B6BA0),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showDeleteConfirmation(Litter litter) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Litter?'),
        content: Text('Are you sure you want to delete litter ${litter.id}? This action cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              try {
                await _db.deleteLitter(litter.id);
                await _refreshLitters();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
            duration: const Duration(milliseconds: 800),
                      content: Text('Litter deleted'),
                      backgroundColor: appSurface(0xFFD44C47),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
            duration: const Duration(milliseconds: 800),
                      content: Text('Error deleting litter: $e'),
                      backgroundColor: Colors.red,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              }
            },
            style: TextButton.styleFrom(foregroundColor: appColor(0xFFD44C47)),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    return FormatUtils.formatDate(date);
  }

  void _showKitMenu(
    Litter litter,
    Kit kit,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(20),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.all(16),
              child: Row(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Kit ${_getKitDisplayTag(litter, kit)}',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        kit.status,
                        style: TextStyle(
                          fontSize: 14,
                          color: appColor(0xFF787774),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            if (kit.isArchived) ...[
              _buildMenuItem(
                Icons.restore,
                'Restore to Active',
                true,
                () async {
                  Navigator.pop(context);
                  final dob = litter.kindleDate ?? litter.dob;
                  final ageDays = dob != null
                      ? DateTime.now().difference(dob).inDays
                      : litter.ageDays;
                  final String restoredStatus = ageDays >= 49 ? 'Weaned' : 'Nursing';

                  final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                  if (litterIndex != -1) {
                    final updatedKits = litters[litterIndex].kits.map((k) {
                      if (k.id == kit.id) {
                        return k.copyWith(status: restoredStatus, price: null, details: null);
                      }
                      return k;
                    }).toList();

                    final aliveCount = updatedKits.where((k) =>
                      !k.isArchived &&
                      k.status.toLowerCase() != 'dead' &&
                      k.status.toLowerCase() != 'died' &&
                      k.status.toLowerCase() != 'fostered'
                    ).length;

                    final updatedLitter = litters[litterIndex].copyWith(
                      kits: updatedKits,
                      aliveKits: aliveCount,
                      status: (litters[litterIndex].status.toLowerCase() == 'sold' || litters[litterIndex].status.toLowerCase() == 'archived') ? 'Nursing' : litters[litterIndex].status,
                    );
                    await _db.updateLitter(updatedLitter);

                    if (updatedLitter.doeId.isNotEmpty) {
                      await _db.restoreDoeNursingStatus(updatedLitter.doeId, updatedLitter);
                    }

                    notifyDataChanged();
                    await _refreshLitters();
                  }

                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
            duration: const Duration(milliseconds: 800),
                        content: Text('Kit restored to $restoredStatus'),
                        backgroundColor: appSurface(0xFF7B6BA0),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              ),
              _buildMenuItem(
                Icons.delete_outline,
                'Delete Record',
                false,
                () {
                  setState(() {
                    final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                    if (litterIndex != -1) {
                      litters[litterIndex] = litters[litterIndex].copyWith(
                        kits: litters[litterIndex].kits.where((k) => k.id != kit.id).toList(),
                      );
                    }
                  });
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
            duration: const Duration(milliseconds: 800),
                      content: Text('Kit deleted'),
                      backgroundColor: appSurface(0xFFD44C47),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                isDestructive: true,
              ),
            ] else ...[
              if (kit.status == 'Nursing')
                _buildMenuItem(
                  Icons.content_cut,
                  'Wean Kit',
                  true,
                  () async {
                    // ÃƒÂ¢ÂÃ…â€™ DELETE OR COMMENT OUT THIS LINE:
                    // Navigator.pop(context);

                    // ÃƒÂ¢Ã…â€œâ‚¬Â¦ The _buildMenuItem wrapper already pops the context,
                    // so we just run the logic directly:

                    final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                    if (litterIndex != -1) {
                      final updatedKits = litters[litterIndex].kits.map((k) {
                        if (k.id == kit.id) {
                          return k.copyWith(status: 'Weaned');
                        }
                        return k;
                      }).toList();

                      final updatedLitter = litters[litterIndex].copyWith(kits: updatedKits);
                      await _db.updateLitter(updatedLitter);
                      await _db.handleWeanFosteredKits(
                        weanedLitter: updatedLitter,
                        weanedKitIds: [kit.id],
                      );
                      await _refreshLitters();
                    }

                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Kit weaned'),
                          backgroundColor: appSurface(0xFF7B6BA0),
                          behavior: SnackBarBehavior.floating,
                          duration: Duration(milliseconds: 800),
                        ),
                      );
                    }
                  },
                ),
              if (kit.status == 'Weaned')
                _buildMenuItem(
                  Icons.trending_up,
                  'Grow Out',
                  true,
                  () async {
                    // ÃƒÂ¢Ã…â€œâ‚¬Â¦ ADD: Show loading indicator
                    showDialog(
                      context: context,
                      barrierDismissible: false,
                      builder: (context) => Center(
                        child: CircularProgressIndicator(
                          valueColor: AlwaysStoppedAnimation<Color>(appColor(0xFF7B6BA0)),
                        ),
                      ),
                    );

                    try {
                      final litterIndex = litters.indexWhere((l) => l.id == litter.id);
                      if (litterIndex != -1) {
                        final updatedKits = litters[litterIndex].kits.map((k) {
                          if (k.id == kit.id) {
                            return k.copyWith(status: 'GrowOut');
                          }
                          return k;
                        }).toList();

                        final updatedLitter = litters[litterIndex].copyWith(kits: updatedKits);
                        await _db.updateLitter(updatedLitter);
                        await _refreshLitters();
                      }

                      // ÃƒÂ¢Ã…â€œâ‚¬Â¦ Close loading dialog
                      if (mounted) {
                        Navigator.pop(context);

                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
            duration: const Duration(milliseconds: 800),
                            content: Text('Kit moved to grow out'),
                            backgroundColor: appSurface(0xFF7B6BA0),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    } catch (e) {
                      // ÃƒÂ¢Ã…â€œâ‚¬Â¦ Handle errors
                      print('ÃƒÂ¢ÂÃ…â€™ Error updating kit: $e');
                      if (mounted) {
                        Navigator.pop(context); // Close loading
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
            duration: const Duration(milliseconds: 800),
                            content: Text('Error: $e'),
                            backgroundColor: Colors.red,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    }
                  },
                ),
              if (kit.status == 'GrowOut')
                _buildMenuItem(
                  Icons.star,
                  'Promote to Mature',
                  true,
                  () {
                    _promoteKitToMature(litter, kit);
                  },
                ),
              _buildMenuItem(
                Icons.attach_money,
                'Sell Kit',
                false,
                () {
                  _showSellKitDialog(litter, kit);
                },
              ),
              _buildMenuItem(
                Icons.medical_services_outlined,
                'Health Record',
                false,
                () {
                  _showKitHealthRecord(litter, kit);
                },
              ),
              if (SettingsService.instance.meatProductionEnabled)
                _buildMenuItem(
                  Icons.restaurant,
                  'Harvest / Butcher',
                  false,
                  () {
                    _showButcherKitDialog(litter, kit);
                  },
                ),
              _buildMenuItem(
                Icons.warning_amber,
                'Quarantine',
                false,
                () {
                  _quarantineKit(litter, kit);
                },
              ),
              _buildMenuItem(
                Icons.scale,
                'Log Weight',
                false,
                () {
                  _logKitWeight(litter, kit);
                },
              ),
              _buildMenuItem(
                Icons.dangerous,
                'Mark as Died',
                false,
                () {
                  _markKitAsDied(litter, kit);
                },
                isDestructive: true,
              ),
            ],
            SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  Widget _buildMenuItem(
    IconData icon,
    String label,
    bool isPrimary,
    VoidCallback onTap, {
    bool isDestructive = false,
  }) {
    return InkWell(
      onTap: () {
        Navigator.pop(
          context,
        );
        onTap();
      },
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 14,
        ),
        decoration: BoxDecoration(
          color: isPrimary
              ? Color(
                  0xFFEDE9FE,
                )
              : Colors.transparent,
          border: isPrimary
              ? Border(
                  left: BorderSide(
                    color: Color(
                      0xFF7B6BA0,
                    ),
                    width: 4,
                  ),
                )
              : Border(
                  bottom: BorderSide(
                    color: Color(
                      0xFFF7F7F5,
                    ),
                  ),
                ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: isDestructive
                  ? Color(
                      0xFFD44C47,
                    )
                  : (isPrimary
                      ? Color(
                          0xFF7B6BA0,
                        )
                      : Color(
                          0xFF787774,
                        )),
              size: 24,
            ),
            SizedBox(
              width: 14,
            ),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                color: isDestructive
                    ? Color(
                        0xFFD44C47,
                      )
                    : (isPrimary
                        ? Color(
                            0xFF7B6BA0,
                          )
                        : appColor(0xDD000000, 0xFFF1F3F9)),
                fontWeight: isPrimary ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== BARN/CAGE HELPERS ====================

  int _countLittersInLocation(String location, [String? cage]) {
    return litters.where((l) {
      if (cage != null) {
        return l.location == location && l.cage == cage;
      }
      return l.location == location;
    }).length;
  }

  int _countLittersInBarn(Barn barn) {
    int total = 0;
    for (var row in barn.rows) {
      total += _countLittersInLocation(row.name);
    }
    return total;
  }

  int _getTotalLitters() {
    return litters.length;
  }

  int _getUnassignedLitterCount() {
    return litters.where((l) => l.location.isEmpty || l.location == 'Unknown' || l.location == 'Unassigned').length;
  }

  // ==================== BARN DRAWER ====================

  Future<void> _showBarnDrawer() async {
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Barn Drawer',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerLeft,
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: MediaQuery.of(context).size.width * 0.85,
              height: MediaQuery.of(context).size.height,
              decoration: BoxDecoration(
                color: kAppCardWhite,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.3),
                    blurRadius: 10,
                    offset: const Offset(2, 0),
                  ),
                ],
              ),
              child: StatefulBuilder(
                builder: (context, setModalState) {
                  return Column(
                    children: [
                      // Header
                      Container(
                        padding: const EdgeInsets.fromLTRB(20, 50, 20, 20),
                        decoration: BoxDecoration(
                          color: appSurface(0xFFF7F7F5),
                          border: Border(bottom: BorderSide(color: appSurface(0xFFE9E9E7))),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(PhosphorIcons.warehouse(PhosphorIconsStyle.duotone), color: appColor(0xFF7B6BA0), size: 20),
                                        const SizedBox(width: 8),
                                        Text(
                                          'BARN & CAGES',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: appColor(0xFF787774),
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Manage your layout',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: appColor(0xFF9B9A97),
                                      ),
                                    ),
                                  ],
                                ),
                                GestureDetector(
                                  onTap: () {
                                    setModalState(() {
                                      _isBarnEditMode = !_isBarnEditMode;
                                    });
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: _isBarnEditMode ? appSurface(0xFF7B6BA0) : kAppCardWhite,
                                      border: Border.all(
                                        color: _isBarnEditMode ? appSurface(0xFF7B6BA0) : appSurface(0xFFE9E9E7),
                                      ),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _isBarnEditMode ? 'Done' : 'Manage',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: _isBarnEditMode ? Colors.white : appColor(0xDD000000, 0xFFF1F3F9),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          _isBarnEditMode ? Icons.check : Icons.edit,
                                          size: 16,
                                          color: _isBarnEditMode ? Colors.white : appColor(0xDD000000, 0xFFF1F3F9),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      // Body
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.all(12),
                          children: [
                            if (!_isBarnEditMode) ...[
                              _buildBarnTreeItem(
                                icon: Icons.grid_view,
                                label: 'All Locations',
                                count: _getTotalLitters(),
                                isActive: _locationFilter == null,
                                onTap: () {
                                  setState(() => _locationFilter = null);
                                  Navigator.pop(context);
                                },
                              ),
                              _buildBarnTreeItem(
                                icon: Icons.warning_amber,
                                label: 'Unassigned',
                                count: _getUnassignedLitterCount(),
                                isActive: _locationFilter == 'Unassigned',
                                onTap: () {
                                  setState(() => _locationFilter = 'Unassigned');
                                  Navigator.pop(context);
                                },
                                isWarning: true,
                              ),
                              Container(
                                height: 1,
                                color: appSurface(0xFFE9E9E7),
                                margin: const EdgeInsets.symmetric(vertical: 12),
                              ),
                            ],
                            ..._barns.map((barn) => _buildLitterBarnSection(
                                  barn,
                                  setModalState,
                                  context,
                                )),
                          ],
                        ),
                      ),
                      // Add Barn button in edit mode
                      if (_isBarnEditMode)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: kAppCardWhite,
                            border: Border(top: BorderSide(color: appSurface(0xFFE9E9E7))),
                          ),
                          child: ElevatedButton(
                            onPressed: () => _addBarn(setModalState),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: appSurface(0xFFEDE9FE),
                              foregroundColor: appColor(0xFF7B6BA0),
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5),
                              ),
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.add_circle_outline, size: 20),
                                SizedBox(width: 8),
                                Text(
                                  'Add New Barn / Building',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(-1.0, 0.0),
            end: Offset.zero,
          ).animate(CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          )),
          child: child,
        );
      },
    );
  }

  Widget _buildBarnTreeItem({
    required IconData icon,
    required String label,
    required int count,
    required bool isActive,
    required VoidCallback onTap,
    bool isWarning = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: isActive ? appSurface(0xFFEDE9FE) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: isActive ? Border.all(color: appSurface(0xFF7B6BA0)) : Border.all(color: Colors.transparent),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: isWarning ? appColor(0xFFD97706) : (isActive ? appColor(0xFF7B6BA0) : appColor(0xFF787774)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                  color: isWarning ? appColor(0xFFD97706) : (isActive ? appColor(0xFF7B6BA0) : appColor(0xDD000000, 0xFFF1F3F9)),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: isActive ? kAppCardWhite : appSurface(0xFFF7F7F5),
                border: Border.all(
                  color: isActive ? appSurface(0xFF7B6BA0) : appSurface(0xFFE9E9E7),
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                count.toString(),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isActive ? appColor(0xFF7B6BA0) : appColor(0xFF787774),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLitterBarnSection(Barn barn, StateSetter setModalState, BuildContext dialogContext) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          margin: const EdgeInsets.only(top: 16, bottom: 6),
          decoration: BoxDecoration(
            color: appSurface(0xFFEDE9FE),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  barn.name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: appColor(0xFF37352F),
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              if (_isBarnEditMode && _countLittersInBarn(barn) == 0)
                IconButton(
                  icon: Icon(Icons.delete_outline, size: 18, color: appColor(0xFF9B9A97)),
                  onPressed: () => _deleteBarn(barn, setModalState),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
            ],
          ),
        ),
        ...barn.rows.map((row) {
          return Container(
            margin: const EdgeInsets.only(left: 10, bottom: 6),
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: appSurface(0xFFE9E9E7), width: 2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_isBarnEditMode)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            row.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (_countLittersInLocation(row.name) == 0)
                          IconButton(
                            icon: Icon(Icons.delete_outline, size: 16, color: appColor(0xFF9B9A97)),
                            onPressed: () => _deleteRow(barn, row, setModalState),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                      ],
                    ),
                  )
                else
                  _buildBarnTreeItem(
                    icon: Icons.view_list,
                    label: row.name,
                    count: _countLittersInLocation(row.name),
                    isActive: _locationFilter == row.name,
                    onTap: () {
                      setState(() => _locationFilter = row.name);
                      Navigator.pop(dialogContext);
                    },
                  ),
                if (_isBarnEditMode)
                  ...row.cages.map((cage) {
                    final cageCount = _countLittersInLocation(row.name, cage);
                    return Container(
                      margin: const EdgeInsets.only(left: 10, top: 4, bottom: 4),
                      padding: const EdgeInsets.only(left: 12, top: 6, bottom: 6),
                      decoration: BoxDecoration(
                        border: Border(left: BorderSide(color: appSurface(0xFFE9E9E7), width: 2)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            cage,
                            style: TextStyle(fontSize: 14, color: appColor(0xFF787774)),
                          ),
                          if (cageCount == 0)
                            IconButton(
                              icon: Icon(Icons.close, size: 14, color: appColor(0xFF9B9A97)),
                              onPressed: () => _deleteCage(barn, row, cage, setModalState),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            )
                          else
                            Text(
                              'Occupied',
                              style: TextStyle(fontSize: 11, color: appColor(0xFF9B9A97)),
                            ),
                        ],
                      ),
                    );
                  }),
                if (_isBarnEditMode)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: GestureDetector(
                      onTap: () => _addCage(barn, row, setModalState),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: kAppCardWhite,
                          border: Border.all(color: appSurface(0xFF7B6BA0)),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.add, size: 14, color: appColor(0xFF7B6BA0)),
                            SizedBox(width: 4),
                            Text(
                              'Add Cage',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: appColor(0xFF7B6BA0),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }),
        if (_isBarnEditMode)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 8),
            child: GestureDetector(
              onTap: () => _addRow(barn, setModalState),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: kAppCardWhite,
                  border: Border.all(color: appSurface(0xFF7B6BA0)),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add, size: 14, color: appColor(0xFF7B6BA0)),
                    SizedBox(width: 4),
                    Text(
                      'Add Row',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: appColor(0xFF7B6BA0),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ==================== BARN MANAGEMENT ACTIONS ====================

  void _addBarn(StateSetter setModalState) async {
    final TextEditingController controller = TextEditingController();
    final result = await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Barn'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: 'Enter Barn Name'),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Add')),
        ],
      ),
    );

    if (result == true && controller.text.isNotEmpty) {
      final barnId = 'barn_${DateTime.now().millisecondsSinceEpoch}';
      final newBarn = Barn(id: barnId, name: controller.text, rows: []);
      await _db.insertBarn(newBarn.toMap());
      await _refreshLitters();
      setModalState(() {});
    }
  }

  void _addRow(Barn barn, StateSetter setModalState) async {
    final TextEditingController controller = TextEditingController();
    final result = await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Row'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: 'Enter Row Name (e.g. Row C)'),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Add')),
        ],
      ),
    );

    if (result == true && controller.text.isNotEmpty) {
      setModalState(() {
        barn.rows.add(BarnRow(name: controller.text, cages: []));
      });
      await _db.updateBarn(barn.toMap());
      await _refreshLitters();
    }
  }

  void _addCage(Barn barn, BarnRow row, StateSetter setModalState) async {
    final TextEditingController controller = TextEditingController();
    final result = await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Cage'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: 'Enter Cage ID'),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Add')),
        ],
      ),
    );

    if (result == true && controller.text.isNotEmpty) {
      setModalState(() {
        row.cages.add(controller.text);
      });
      await _db.updateBarn(barn.toMap());
      await _refreshLitters();
    }
  }

  void _deleteBarn(Barn barn, StateSetter setModalState) async {
    if (_countLittersInBarn(barn) > 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Cannot delete barn with active litters')),
        );
      }
      return;
    }

    final result = await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Barn'),
        content: Text('Are you sure you want to delete ${barn.name}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (result == true) {
      await _db.deleteBarn(barn.id);
      await _refreshLitters();
      setModalState(() {});
    }
  }

  void _deleteRow(Barn barn, BarnRow row, StateSetter setModalState) async {
    if (_countLittersInLocation(row.name) > 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Cannot delete row with active litters')),
        );
      }
      return;
    }

    final result = await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Row'),
        content: Text('Are you sure you want to delete ${row.name}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (result == true) {
      setModalState(() {
        barn.rows.remove(row);
      });
      await _db.updateBarn(barn.toMap());
      await _refreshLitters();
    }
  }

  void _deleteCage(Barn barn, BarnRow row, String cage, StateSetter setModalState) async {
    if (_countLittersInLocation(row.name, cage) > 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Cage has active litters')),
        );
      }
      return;
    }

    setModalState(() {
      row.cages.remove(cage);
    });
    await _db.updateBarn(barn.toMap());
    await _refreshLitters();
  }

  Future<void> _showFilterModal() async {
    await showDialog(
      context: context,
      builder: (
        context,
      ) =>
          StatefulBuilder(
        builder: (
          context,
          setModalState,
        ) {
          return Center(
            child: Container(
              width: MediaQuery.of(
                    context,
                  ).size.width *
                  0.9,
              margin: EdgeInsets.symmetric(
                horizontal: 20,
              ),
              decoration: BoxDecoration(
                color: kAppCardWhite,
                borderRadius: BorderRadius.circular(
                  12,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: EdgeInsets.all(
                      16,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Filter List',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.close,
                          ),
                          onPressed: () => Navigator.pop(
                            context,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 20,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Age',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(
                              0xFF787774,
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 8,
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            _buildFilterChip(
                              'Any',
                              'age',
                              'all',
                              setModalState,
                            ),
                            _buildFilterChip(
                              'Under 4 Wks',
                              'age',
                              'young',
                              setModalState,
                            ),
                            _buildFilterChip(
                              '4-8 Wks',
                              'age',
                              'mid',
                              setModalState,
                            ),
                            _buildFilterChip(
                              '8+ Wks',
                              'age',
                              'old',
                              setModalState,
                            ),
                          ],
                        ),
                        SizedBox(
                          height: 20,
                        ),
                        Text(
                          'Weight',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(
                              0xFF787774,
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 8,
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            _buildFilterChip(
                              'Any',
                              'weight',
                              'all',
                              setModalState,
                            ),
                            _buildFilterChip(
                              'Under 2 ${FormatUtils.weightUnit}',
                              'weight',
                              'light',
                              setModalState,
                            ),
                            _buildFilterChip(
                              '2 ${FormatUtils.weightUnit} +',
                              'weight',
                              'heavy',
                              setModalState,
                            ),
                          ],
                        ),
                        SizedBox(
                          height: 20,
                        ),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: () {
                              Navigator.pop(
                                context,
                              );
                              setState(
                                () {},
                              );
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Color(
                                0xFF7B6BA0,
                              ),
                              padding: EdgeInsets.symmetric(
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  12,
                                ),
                              ),
                            ),
                            child: Text(
                              'Apply Filters',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 20,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFilterChip(
    String label,
    String category,
    String value,
    StateSetter setModalState,
  ) {
    final isSelected = _filters[category] == value;

    return GestureDetector(
      onTap: () {
        setModalState(
          () {
            _filters[category] = value;
          },
        );
      },
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 8,
        ),
        decoration: BoxDecoration(
          color: isSelected
              ? Color(
                  0xFFEDE9FE,
                )
              : Colors.transparent,
          border: Border.all(
            color: isSelected
                ? Color(
                    0xFF7B6BA0,
                  )
                : Color(
                    0xFFE9E9E7,
                  ),
          ),
          borderRadius: BorderRadius.circular(
            8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            color: isSelected
                ? Color(
                    0xFF7B6BA0,
                  )
                : appColor(0xDD000000, 0xFFF1F3F9),
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Future<void> _showAddLitterDialog() async {
    _searchFocusNode.canRequestFocus = false;
    FocusScope.of(context).unfocus();
    final result = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      builder: (ctx) => AddLitterSheet(
        barns: _barns,
        onComplete: () async {
          await _refreshLitters();
        },
      ),
    );
    if (result == true && mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            duration: const Duration(milliseconds: 800),
          content: Text('Litter added successfully'),
          backgroundColor: appSurface(0xFF7B6BA0),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

class AddLitterSheet extends StatefulWidget {
  final VoidCallback onComplete;
  final List<Barn> barns;

  const AddLitterSheet({Key? key, required this.onComplete, required this.barns}) : super(key: key);

  @override
  State<AddLitterSheet> createState() => _AddLitterSheetState();
}

class _AddLitterSheetState extends State<AddLitterSheet> {
  final DatabaseService _db = DatabaseService();
  final _formKey = GlobalKey<FormState>();

  List<Rabbit> _does = [];
  List<Rabbit> _bucks = [];

  String? _selectedDoeId;
  String? _selectedBuckId;
  DateTime? _breedDate;
  DateTime? _dob;

  final TextEditingController _litterIdController = TextEditingController();
  final TextEditingController _totalKitsController = TextEditingController();
  final TextEditingController _aliveKitsController = TextEditingController();
  final TextEditingController _doesProducedController = TextEditingController();
  final TextEditingController _bucksProducedController = TextEditingController();
  final TextEditingController _peanutsProducedController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  String? _selectedLocation;
  String? _selectedCage;
  List<String> _availableCages = [];

  bool _isMissedLitter = false;
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadRabbits();
    _loadNextLitterId();
  }

  Future<void> _loadRabbits() async {
    setState(() => _isLoading = true);

    try {
      final activeRabbits = await _db.getAllRabbits();
      final archivedRabbits = await _db.getArchivedRabbits();
      final allRabbits = [...activeRabbits, ...archivedRabbits];

      if (mounted) {
        final doesList = allRabbits.where((r) => r.type == RabbitType.doe).toList()
          ..sort((a, b) {
            final aArchived = a.status == RabbitStatus.archived;
            final bArchived = b.status == RabbitStatus.archived;
            if (aArchived != bArchived) {
              return aArchived ? 1 : -1;
            }
            final nameCompare = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            if (nameCompare != 0) return nameCompare;
            final breedCompare = a.breed.toLowerCase().compareTo(b.breed.toLowerCase());
            if (breedCompare != 0) return breedCompare;
            final prefixA = (a.breederPrefix ?? '').trim().toLowerCase();
            final prefixB = (b.breederPrefix ?? '').trim().toLowerCase();
            return prefixA.compareTo(prefixB);
          });
        final bucksList = allRabbits.where((r) => r.type == RabbitType.buck).toList()
          ..sort((a, b) {
            final aArchived = a.status == RabbitStatus.archived;
            final bArchived = b.status == RabbitStatus.archived;
            if (aArchived != bArchived) {
              return aArchived ? 1 : -1;
            }
            final nameCompare = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            if (nameCompare != 0) return nameCompare;
            final breedCompare = a.breed.toLowerCase().compareTo(b.breed.toLowerCase());
            if (breedCompare != 0) return breedCompare;
            final prefixA = (a.breederPrefix ?? '').trim().toLowerCase();
            final prefixB = (b.breederPrefix ?? '').trim().toLowerCase();
            return prefixA.compareTo(prefixB);
          });

        setState(() {
          _does = doesList;
          _bucks = bucksList;
          _isLoading = false;
        });
      }
    } catch (e) {
      print('Error loading rabbits: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadNextLitterId() async {
    try {
      final nextId = await _db.getNextPastLitterId();
      if (mounted) {
        setState(() {
          _litterIdController.text = nextId;
        });
      }
    } catch (e) {
      print('Error loading next litter ID: $e');
      if (mounted) {
        _litterIdController.text = 'P-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
      }
    }
  }

  void _onDoeSelected(String? doeId) async {
    setState(() {
      _selectedDoeId = doeId;
      if (doeId != null) {
        final doeMatches = _does.where((d) => d.id == doeId).toList();
        if (doeMatches.isNotEmpty) {
          final doe = doeMatches.first;

          // Auto pre-fill location & cage if available
          if (doe.location != null && doe.location!.isNotEmpty) {
            _selectedLocation = doe.location;
            _availableCages = [];
            for (var barn in widget.barns) {
              for (var row in barn.rows) {
                if (row.name == doe.location) {
                  _availableCages = row.cages;
                  break;
                }
              }
            }
            if (doe.cage != null && doe.cage!.isNotEmpty) {
              _selectedCage = doe.cage;
            }
          }
        }
      }
    });

    if (doeId != null && _breedDate != null && _dob != null) {
      final collision = await _checkPregnancyCollision(
        doeId: doeId,
        breedDate: _breedDate!,
        dob: _dob!,
      );
      if (collision != null && mounted) {
        final proceed = await _showCollisionAlert(collision);
        if (!proceed && mounted) {
          setState(() {
            _breedDate = null;
            _dob = null;
          });
        }
      }
    }
  }

  Future<void> _pickDoe() async {
    final selectedDoe = _selectedDoeId != null ? _does.where((d) => d.id == _selectedDoeId).firstOrNull : null;
    final picked = await showRabbitPickerBottomSheet(
      context: context,
      title: 'Select Doe',
      rabbits: _does,
      selectedRabbit: selectedDoe,
    );
    if (picked != null) {
      _onDoeSelected(picked.id);
    }
  }

  Future<void> _pickBuck() async {
    final selectedBuck = _selectedBuckId != null ? _bucks.where((b) => b.id == _selectedBuckId).firstOrNull : null;
    final picked = await showRabbitPickerBottomSheet(
      context: context,
      title: 'Select Buck',
      rabbits: _bucks,
      selectedRabbit: selectedBuck,
    );
    if (picked != null) {
      setState(() => _selectedBuckId = picked.id);
    }
  }

  Widget _buildRabbitNameWidget(Rabbit rabbit, {double fontSize = 15}) {
    final isDoe = rabbit.type == RabbitType.doe;
    final isArchived = rabbit.status == RabbitStatus.archived;
    final nameColor = isDoe
        ? (isArchived ? appColor(0xFFF48FB1) : appColor(0xFFE04F9F))
        : (isArchived ? appColor(0xFF80BFFF) : appColor(0xFF2196F3));
    final prefix = (rabbit.breederPrefix ?? '').trim();
    final name = rabbit.name.trim();
    final ear = (rabbit.earNumber?.trim().isNotEmpty == true
            ? rabbit.earNumber!.trim()
            : (rabbit.id.length >= 6 ? rabbit.id.substring(0, 6) : rabbit.id).trim())
        .toUpperCase();

    return Text.rich(
      TextSpan(
        children: [
          if (prefix.isNotEmpty)
            TextSpan(
              text: '$prefix ',
              style: TextStyle(
                color: appColor(0xFF787774),
                fontWeight: FontWeight.w700,
              ),
            ),
          TextSpan(
            text: name,
            style: TextStyle(
              color: nameColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (ear.isNotEmpty && !name.toUpperCase().endsWith(ear))
            TextSpan(
              text: ' $ear',
              style: TextStyle(
                color: appColor(0xFF787774),
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
      style: TextStyle(fontSize: fontSize),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildRabbitSelectorField({
    required String label,
    required Rabbit? selectedRabbit,
    required VoidCallback onTap,
    required IconData prefixIcon,
    required Color prefixColor,
    String? Function(String?)? validator,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: FormField<String>(
        validator: validator,
        initialValue: selectedRabbit?.id,
        builder: (state) {
          final hasError = state.hasError;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InputDecorator(
                decoration: InputDecoration(
                  labelText: label,
                  labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                  floatingLabelStyle: TextStyle(
                    color: hasError ? Colors.red : appColor(0xFF4F4F56),
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  prefixIcon: Icon(prefixIcon, color: prefixColor, size: 20),
                  suffixIcon: Icon(Icons.arrow_drop_down, color: appColor(0xFF4F4F56)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: hasError ? Colors.red : kLilacLight),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5),
                  ),
                  filled: true,
                  fillColor: kAppCardWhite,
                ),
                child: selectedRabbit != null
                    ? _buildRabbitNameWidget(selectedRabbit, fontSize: 14.5)
                    : Text(
                        label.startsWith('Select ') ? label : 'Select $label',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w400,
                          color: kNeutral400,
                        ),
                      ),
              ),
              if (hasError)
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4),
                  child: Text(
                    state.errorText ?? '',
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildOutlinedField({
    required String label,
    required TextEditingController controller,
    String? hint,
    IconData? prefixIcon,
    TextInputType? keyboardType,
    int? maxLines = 1,
    int? minLines,
    TextInputAction? textInputAction,
    Function(String)? onChanged,
    String? Function(String?)? validator,
  }) {
    final bool isMulti = (maxLines != null && maxLines > 1) || maxLines == null;
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType ?? (isMulti ? TextInputType.multiline : TextInputType.text),
      textInputAction: textInputAction ?? (isMulti ? TextInputAction.newline : null),
      maxLines: maxLines,
      minLines: minLines ?? (isMulti ? 2 : null),
      onChanged: onChanged,
      validator: validator,
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: appColor(0xFF3A3A3C)),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
        floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
        hintText: hint,
        hintStyle: TextStyle(color: kNeutral400, fontWeight: FontWeight.w400, fontSize: 14),
        prefixIcon: prefixIcon != null ? Icon(prefixIcon, color: appColor(0xFF4F4F56), size: 18) : null,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
        filled: true,
        fillColor: kAppCardWhite,
      ),
    );
  }

  Widget _buildDatePickerField({
    required String label,
    required DateTime? value,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
          floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
          filled: true,
          fillColor: kAppCardWhite,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                value != null ? FormatUtils.formatDate(value) : 'Select date',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: value != null ? appColor(0xFF787774) : appColor(0xFFA0A0A0),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Icon(Icons.calendar_today_rounded, color: appColor(0xFF787774), size: 16),
          ],
        ),
      ),
    );
  }

  Future<String?> _checkPregnancyCollision({
    required String doeId,
    required DateTime breedDate,
    required DateTime dob,
  }) async {
    final doeMatches = _does.where((d) => d.id == doeId).toList();
    if (doeMatches.isEmpty) return null;
    final doe = doeMatches.first;

    final gestationDays = doe.customGestationDay ?? SettingsService.instance.gestationDays;

    // 1. Check active pregnancy / bred status
    if (doe.status == RabbitStatus.pregnant || doe.status == RabbitStatus.palpateDue || doe.lastBreedDate != null) {
      final activeStart = doe.lastBreedDate ?? doe.dueDate?.subtract(Duration(days: gestationDays));
      final activeEnd = doe.dueDate ?? (activeStart != null ? activeStart.add(Duration(days: gestationDays)) : null);
      if (activeStart != null && activeEnd != null) {
        if (!breedDate.isAfter(activeEnd) && !dob.isBefore(activeStart)) {
          return '${doe.name} is currently recorded as pregnant/bred from ${FormatUtils.formatDate(activeStart)} to ${FormatUtils.formatDate(activeEnd)}. The selected dates (${FormatUtils.formatDate(breedDate)} - ${FormatUtils.formatDate(dob)}) collide with this pregnancy.';
        }
      }
    }

    // 2. Check existing litters for this doe
    try {
      final allLitters = await _db.getLitters();
      final litters = allLitters.where((l) => l.doeId == doeId).toList();
      for (final litter in litters) {
        final lBreed = litter.breedDate;
        final lDob = litter.dob;
        if (!breedDate.isAfter(lDob) && !dob.isBefore(lBreed)) {
          return 'The selected dates (${FormatUtils.formatDate(breedDate)} - ${FormatUtils.formatDate(dob)}) collide with existing litter "${litter.id}" (${FormatUtils.formatDate(lBreed)} - ${FormatUtils.formatDate(lDob)}).';
        }
      }
    } catch (e) {
      print('Error checking pregnancy collisions: $e');
    }

    return null;
  }

  Future<bool> _showCollisionAlert(String message) async {
    return await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => BrightPurpleDialog(
        titleWidget: const Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.white, size: 22),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Pregnancy Collision',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ],
        ),
        content: message,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Change Dates', style: TextStyle(fontWeight: FontWeight.w600, color: appColor(0xFF7B6BA0))),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              elevation: 0,
            ),
            child: const Text('Proceed Anyway', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
          ),
        ],
      ),
    ) ?? false;
  }

  Future<void> _selectBreedDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _breedDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      builder: (context, child) {
        if (isAppDark) return child!;
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: appColor(0xFF7B6BA0),
              onPrimary: Colors.white,
              onSurface: appColor(0xFF333333),
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _breedDate = picked;
        Rabbit? doe;
        if (_selectedDoeId != null) {
          final matches = _does.where((d) => d.id == _selectedDoeId).toList();
          if (matches.isNotEmpty) doe = matches.first;
        }
        final gestationDays = doe?.customGestationDay ?? SettingsService.instance.gestationDays;
        final daysToAdd = gestationDays > 0 ? gestationDays : 31;
        _dob = _breedDate!.add(Duration(days: daysToAdd));
      });

      if (_selectedDoeId != null && _breedDate != null && _dob != null) {
        final collision = await _checkPregnancyCollision(
          doeId: _selectedDoeId!,
          breedDate: _breedDate!,
          dob: _dob!,
        );
        if (collision != null && mounted) {
          final proceed = await _showCollisionAlert(collision);
          if (!proceed && mounted) {
            setState(() => _breedDate = null);
          }
        }
      }
    }
  }

  Future<void> _selectDob(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dob ?? (_breedDate != null ? _breedDate!.add(Duration(days: SettingsService.instance.gestationDays)) : DateTime.now()),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      builder: (context, child) {
        if (isAppDark) return child!;
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: appColor(0xFF7B6BA0),
              onPrimary: Colors.white,
              onSurface: appColor(0xFF333333),
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _dob = picked;
        if (_breedDate == null) {
          Rabbit? doe;
          if (_selectedDoeId != null) {
            final matches = _does.where((d) => d.id == _selectedDoeId).toList();
            if (matches.isNotEmpty) doe = matches.first;
          }
          final gestationDays = doe?.customGestationDay ?? SettingsService.instance.gestationDays;
          _breedDate = _dob!.subtract(Duration(days: gestationDays));
        }
      });

      if (_selectedDoeId != null && _breedDate != null && _dob != null) {
        final collision = await _checkPregnancyCollision(
          doeId: _selectedDoeId!,
          breedDate: _breedDate!,
          dob: _dob!,
        );
        if (collision != null && mounted) {
          final proceed = await _showCollisionAlert(collision);
          if (!proceed && mounted) {
            setState(() => _dob = null);
          }
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Rabbit? selectedDoe;
    if (_selectedDoeId != null) {
      final doeMatches = _does.where((d) => d.id == _selectedDoeId).toList();
      if (doeMatches.isNotEmpty) selectedDoe = doeMatches.first;
    }
    Rabbit? selectedBuck;
    if (_selectedBuckId != null) {
      final buckMatches = _bucks.where((b) => b.id == _selectedBuckId).toList();
      if (buckMatches.isNotEmpty) selectedBuck = buckMatches.first;
    }

    return Container(
      height: MediaQuery.of(context).size.height * 0.92,
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          // Header matching Log Breeding & Log Birth Purple Theme
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
            decoration: BoxDecoration(
              color: appSurface(0xFFE6BEFE),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: appSurface(0xFF4A3E6D).withOpacity(0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Add Past Litter',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: appColor(0xFF4A3E6D),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: kAppCardWhite.withOpacity(0.6),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.close_rounded, color: appColor(0xFF4A3E6D), size: 20),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Body
          if (_isLoading)
            Expanded(
              child: Center(
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(appColor(0xFF7B6BA0)),
                ),
              ),
            )
          else
            Expanded(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Litter ID
                      _buildOutlinedField(
                        label: 'Litter ID',
                        controller: _litterIdController,
                        prefixIcon: Icons.tag,
                        validator: (value) => value?.isEmpty ?? true ? 'Litter ID is required' : null,
                      ),
                      const SizedBox(height: 14),

                      // 2. Doe Selection
                      _does.isEmpty
                          ? Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: appSurface(0xFFFFF3CD),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: appSurface(0xFFFFE58F)),
                              ),
                              child: Text(
                                'No does available. Please add a doe first.',
                                style: TextStyle(color: appColor(0xFF856404), fontWeight: FontWeight.w600, fontSize: 13),
                              ),
                            )
                          : _buildRabbitSelectorField(
                              label: 'Select Doe',
                              selectedRabbit: selectedDoe,
                              onTap: _pickDoe,
                              prefixIcon: Icons.female_rounded,
                              prefixColor: appColor(0xFFE04F9F),
                              validator: (_) => _selectedDoeId == null ? 'Please select a doe' : null,
                            ),
                      const SizedBox(height: 14),

                      // 3. Buck Selection
                      _bucks.isEmpty
                          ? Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: appSurface(0xFFFFF3CD),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: appSurface(0xFFFFE58F)),
                              ),
                              child: Text(
                                'No bucks available. Please add a buck first.',
                                style: TextStyle(color: appColor(0xFF856404), fontWeight: FontWeight.w600, fontSize: 13),
                              ),
                            )
                          : _buildRabbitSelectorField(
                              label: 'Select Buck',
                              selectedRabbit: selectedBuck,
                              onTap: _pickBuck,
                              prefixIcon: Icons.male_rounded,
                              prefixColor: appColor(0xFF2196F3),
                              validator: (_) => _selectedBuckId == null ? 'Please select a buck' : null,
                            ),
                      const SizedBox(height: 14),

                      // 4. Bred Date & Date of Birth side by side
                      Row(
                        children: [
                          Expanded(
                            child: _buildDatePickerField(
                              label: 'Bred Date',
                              value: _breedDate,
                              onTap: () => _selectBreedDate(context),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _buildDatePickerField(
                              label: 'Date of Birth',
                              value: _dob,
                              onTap: () => _selectDob(context),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // 5. If not Missed Litter, show Kit Counts
                      if (!_isMissedLitter) ...[
                        // Row: Kits Born & Kits Alive
                        Row(
                          children: [
                            Expanded(
                              child: _buildOutlinedField(
                                label: 'Kits Born',
                                controller: _totalKitsController,
                                keyboardType: TextInputType.number,
                                onChanged: (val) {
                                  if (_aliveKitsController.text.isEmpty || int.tryParse(_aliveKitsController.text) == null) {
                                    _aliveKitsController.text = val;
                                  }
                                  setState(() {});
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildOutlinedField(
                                label: 'Kits Alive',
                                controller: _aliveKitsController,
                                keyboardType: TextInputType.number,
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Row: Does & Bucks
                        Row(
                          children: [
                            Expanded(
                              child: _buildOutlinedField(
                                label: 'Does',
                                controller: _doesProducedController,
                                keyboardType: TextInputType.number,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildOutlinedField(
                                label: 'Bucks',
                                controller: _bucksProducedController,
                                keyboardType: TextInputType.number,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Peanuts
                        _buildOutlinedField(
                          label: 'Peanuts',
                          controller: _peanutsProducedController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 14),

                        // Notes Box
                        _buildOutlinedField(
                          label: 'Notes',
                          controller: _notesController,
                          maxLines: 2,
                        ),
                        const SizedBox(height: 14),
                      ],

                      // 6. Missed Litter Tab / Toggle
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _isMissedLitter = !_isMissedLitter),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          decoration: BoxDecoration(
                            color: _isMissedLitter ? appSurface(0xFFE0F2FE) : kLilacWash,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _isMissedLitter ? appSurface(0xFF86DAFF) : kLilacLight,
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Missed Litter',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 15,
                                      color: _isMissedLitter ? appColor(0xFF0369A1) : kLilacText,
                                    ),
                                  ),
                                  if (_isMissedLitter)
                                    Padding(
                                      padding: EdgeInsets.only(top: 2),
                                      child: Text(
                                        'Doe did not conceive. Status will reset to Open.',
                                        style: TextStyle(fontSize: 11, color: appColor(0xFF0284C7), fontWeight: FontWeight.w500),
                                      ),
                                    ),
                                ],
                              ),
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                width: 44,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: _isMissedLitter ? appSurface(0xFF0284C7) : kAppCardWhite,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: _isMissedLitter ? appSurface(0xFF0284C7) : appSurface(0xFFC7C7CC),
                                    width: 1.5,
                                  ),
                                ),
                                child: Stack(
                                  children: [
                                    AnimatedAlign(
                                      duration: const Duration(milliseconds: 200),
                                      alignment: _isMissedLitter ? Alignment.centerRight : Alignment.centerLeft,
                                      child: Padding(
                                        padding: const EdgeInsets.all(2),
                                        child: Container(
                                          width: 18,
                                          height: 18,
                                          decoration: BoxDecoration(
                                            color: kAppCardWhite,
                                            shape: BoxShape.circle,
                                            boxShadow: [
                                              BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1))
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      if (_isMissedLitter) ...[
                        _buildOutlinedField(
                          label: 'Notes',
                          controller: _notesController,
                          maxLines: 2,
                        ),
                        const SizedBox(height: 14),
                      ],

                      // 7. Location and Cage in the last (side by side)
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _selectedLocation,
                              decoration: InputDecoration(
                                labelText: 'Location',
                                labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                                floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                                floatingLabelBehavior: FloatingLabelBehavior.always,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
                                filled: true,
                                fillColor: kAppCardWhite,
                              ),
                              items: widget.barns
                                  .expand((barn) => barn.rows.map((row) {
                                        return DropdownMenuItem<String>(
                                          value: row.name,
                                          child: Text(row.name, style: const TextStyle(fontSize: 14)),
                                        );
                                      }))
                                  .toList(),
                              onChanged: (value) {
                                setState(() {
                                  _selectedLocation = value;
                                  _selectedCage = null;
                                  _availableCages = [];
                                  for (var barn in widget.barns) {
                                    for (var row in barn.rows) {
                                      if (row.name == value) {
                                        _availableCages = row.cages;
                                        break;
                                      }
                                    }
                                  }
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _availableCages.isNotEmpty
                                ? DropdownButtonFormField<String>(
                                    value: _selectedCage,
                                    decoration: InputDecoration(
                                      labelText: 'Cage',
                                      labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                                      floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                                      floatingLabelBehavior: FloatingLabelBehavior.always,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
                                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
                                      filled: true,
                                      fillColor: kAppCardWhite,
                                    ),
                                    items: _availableCages.map((cage) {
                                      return DropdownMenuItem<String>(
                                        value: cage,
                                        child: Text(cage, style: const TextStyle(fontSize: 14)),
                                      );
                                    }).toList(),
                                    onChanged: (value) {
                                      setState(() => _selectedCage = value);
                                    },
                                  )
                                : TextFormField(
                                    initialValue: _selectedCage,
                                    decoration: InputDecoration(
                                      labelText: 'Cage',
                                      labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                                      floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                                      floatingLabelBehavior: FloatingLabelBehavior.always,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
                                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
                                      filled: true,
                                      fillColor: kAppCardWhite,
                                    ),
                                    onChanged: (value) => _selectedCage = value,
                                  ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ),

          // Footer Button
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: appSurface(0xFFE9E9E7))),
            ),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _isSaving ? null : _saveLitter,
                style: ElevatedButton.styleFrom(
                  backgroundColor: appSurface(0xFFE6BEFE),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _isSaving
                    ? SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(appColor(0xFF2C2C2E)),
                        ),
                      )
                    : Text(
                        _isMissedLitter ? 'Log Missed Litter' : 'Add Past Litter',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: appColor(0xFF2C2C2E),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _saveLitter() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedDoeId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Please select a doe'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_selectedBuckId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Please select a buck'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_breedDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Please select a Bred Date'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_dob == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Please select Date of Birth'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_dob!.isBefore(_breedDate!)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Date of Birth cannot be before Bred Date'), backgroundColor: Colors.red),
      );
      return;
    }

    final collision = await _checkPregnancyCollision(
      doeId: _selectedDoeId!,
      breedDate: _breedDate!,
      dob: _dob!,
    );
    if (collision != null) {
      final proceed = await _showCollisionAlert(collision);
      if (!proceed) return;
    }

    setState(() => _isSaving = true);

    try {
      final doe = _does.firstWhere((d) => d.id == _selectedDoeId);
      final buck = _bucks.firstWhere((b) => b.id == _selectedBuckId);

      final totalKits = _isMissedLitter ? 0 : (int.tryParse(_totalKitsController.text) ?? 0);
      final aliveKits = _isMissedLitter ? 0 : (int.tryParse(_aliveKitsController.text) ?? totalKits);
      final deadKits = _isMissedLitter ? 0 : (totalKits - aliveKits).clamp(0, totalKits);
      final doesCount = _isMissedLitter ? 0 : (int.tryParse(_doesProducedController.text) ?? 0);
      final bucksCount = _isMissedLitter ? 0 : (int.tryParse(_bucksProducedController.text) ?? 0);
      final peanutsCount = _isMissedLitter ? 0 : (int.tryParse(_peanutsProducedController.text) ?? 0);
      final notesText = _notesController.text.trim().isNotEmpty ? _notesController.text.trim() : null;

      final settings = SettingsService.instance;
      final weanDays = (doe.customWeanWeek ?? settings.weanAge) * 7;
      final ageDays = DateTime.now().difference(_dob!).inDays;
      final bool isWeaned = ageDays >= weanDays;
      final String kitStatus = isWeaned ? 'Weaned' : 'Nursing';
      final String litterStatus = _isMissedLitter ? 'archived' : (isWeaned ? 'Weaned' : 'Nursing');

      // Create kits with collected sex distribution if provided
      final kits = List.generate(aliveKits, (index) {
        String sex = 'U';
        if (index < doesCount) {
          sex = 'F';
        } else if (index < doesCount + bucksCount) {
          sex = 'M';
        }
        final bool isPeanutKit = peanutsCount > 0 && index >= (aliveKits - peanutsCount).clamp(0, aliveKits);
        return Kit(
          id: 'K-${index + 1}',
          sex: sex,
          color: 'Unknown',
          weight: 0.0,
          status: kitStatus,
          details: isPeanutKit ? 'Peanut' : null,
        );
      });

      final newLitter = Litter(
        id: _litterIdController.text.trim().isNotEmpty
            ? _litterIdController.text.trim()
            : await _db.getNextPastLitterId(),
        doeId: doe.id,
        doeName: doe.name,
        buckId: buck.id,
        buckName: buck.name,
        breedDate: _breedDate!,
        dob: _dob!,
        kindleDate: _dob!,
        location: _selectedLocation ?? doe.location ?? '',
        cage: _selectedCage ?? doe.cage ?? '',
        breed: doe.breed,
        status: litterStatus,
        sire: buck.name,
        dam: doe.name,
        totalKits: totalKits,
        aliveKits: aliveKits,
        deadKits: deadKits,
        doesProduced: doesCount,
        bucksProduced: bucksCount,
        peanutsProduced: peanutsCount,
        notes: notesText,
        missedLitter: _isMissedLitter,
        kits: kits,
      );

      // Save to database
      await _db.updateLitter(newLitter);

      // Update doe status accordingly
      final db = await _db.database;
      if (_isMissedLitter || isWeaned || aliveKits == 0) {
        final freshDoe = await _db.getRabbit(doe.id);
        final bool isDoeActiveBred = freshDoe != null && (
          freshDoe.status == RabbitStatus.pregnant ||
          freshDoe.status == RabbitStatus.palpateDue ||
          freshDoe.status == RabbitStatus.resting ||
          (freshDoe.dueDate != null && freshDoe.dueDate!.isAfter(DateTime.now().subtract(const Duration(days: 35))))
        );

        // Only reset doe to open if she was nursing and is not currently pregnant or bred
        if (!isDoeActiveBred && freshDoe?.status == RabbitStatus.nursing) {
          await db.update(
            'rabbits',
            {
              'status': RabbitStatus.open.toString(),
              'kindleDate': null,
              'currentLitterSize': 0,
              'weanDate': null,
              'updatedAt': DateTime.now().toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: [doe.id],
          );
        }
      } else {
        final weanDate = _dob!.add(Duration(days: weanDays));
        await db.update(
          'rabbits',
          {
            'status': RabbitStatus.nursing.toString(),
            'kindleDate': null,
            'currentLitterSize': aliveKits,
            'weanDate': weanDate.toIso8601String(),
            'dueDate': null,
            'lastBreedDate': _breedDate!.toIso8601String(),
            'lastBreedBuckId': buck.id,
            'updatedAt': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [doe.id],
        );

        // Create wean pipeline task if not yet past wean date
        if (weanDate.isAfter(DateTime.now())) {
          await _db.insertTask({
            'id': 'task_wean_${DateTime.now().millisecondsSinceEpoch}',
            'rabbitId': doe.id,
            'litterId': newLitter.id,
            'title': 'Wean Litter',
            'description': '$aliveKits kits ready for weaning',
            'taskType': 'wean',
            'dueDate': weanDate.toIso8601String(),
            'completed': 0,
            'createdAt': DateTime.now().toIso8601String(),
          });
        }
      }

      await _db.syncAllNursingDoes();

      // Sync cage into barn row
      if ((_selectedLocation ?? '').isNotEmpty && (_selectedCage ?? '').isNotEmpty) {
        await _db.syncCageToBarn(_selectedLocation!, _selectedCage!);
      }

      notifyDataChanged();
      Navigator.pop(context, true);
      widget.onComplete();
    } catch (e) {
      print('Error saving litter: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),
            content: Text('Error: $e'),
            backgroundColor: appSurface(0xFFD44C47),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  void dispose() {
    _litterIdController.dispose();
    _totalKitsController.dispose();
    _aliveKitsController.dispose();
    _doesProducedController.dispose();
    _bucksProducedController.dispose();
    _peanutsProducedController.dispose();
    _notesController.dispose();
    super.dispose();
  }
}

class _StatusConfig {
  final Color bgColor;
  final Color textColor;
  _StatusConfig({required this.bgColor, required this.textColor});
}

class EditKitDetailsScreen extends StatefulWidget {
  final Litter litter;
  final Kit kit;
  final VoidCallback onSaved;

  const EditKitDetailsScreen({
    Key? key,
    required this.litter,
    required this.kit,
    required this.onSaved,
  }) : super(key: key);

  @override
  State<EditKitDetailsScreen> createState() => _EditKitDetailsScreenState();
}

class _EditKitDetailsScreenState extends State<EditKitDetailsScreen> {
  late String _selectedSex;
  String? _localImagePath;
  late TextEditingController _nameController;
  late TextEditingController _colorController;
  late TextEditingController _lbsController;
  late TextEditingController _ozController;
  late TextEditingController _notesController;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _selectedSex = widget.kit.sex;
    _localImagePath = widget.kit.imagePath;

    _nameController = TextEditingController(text: widget.kit.name ?? '');

    final String rawColor = widget.kit.color.trim();
    // 1. Color field shows Broken...REMOVE it. It should be blank.
    final String initialColor = (rawColor.toLowerCase() == 'broken' ||
            rawColor.toLowerCase() == 'unknown' ||
            rawColor.toLowerCase() == 'brown tort' ||
            rawColor.isEmpty)
        ? ''
        : rawColor;

    _colorController = TextEditingController(text: initialColor);

    if (widget.kit.weight > 0) {
      final int lbs = widget.kit.weight.floor();
      final double oz = (widget.kit.weight - lbs) * 16.0;
      _lbsController = TextEditingController(text: lbs > 0 ? lbs.toString() : '');
      _ozController = TextEditingController(
        text: oz > 0.01 ? oz.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '') : '',
      );
    } else {
      _lbsController = TextEditingController();
      _ozController = TextEditingController();
    }
    _notesController = TextEditingController(text: widget.kit.details ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _colorController.dispose();
    _lbsController.dispose();
    _ozController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    final picker = ImagePicker();
    final XFile? image = await runExternalActivity(
      () => picker.pickImage(source: source, imageQuality: 80),
    );
    if (image != null) {
      setState(() => _localImagePath = image.path);
    }
  }

  void _showImagePickerOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Add Profile Picture',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: appColor(0xFF2E2D32)),
            ),
            const SizedBox(height: 12),
            _buildPhotoOption(
              icon: Icons.camera_alt,
              label: 'Take Photo',
              onTap: () async {
                Navigator.pop(context);
                await _pickImage(ImageSource.camera);
              },
            ),
            _buildPhotoOption(
              icon: Icons.photo_library,
              label: 'Choose from Gallery',
              onTap: () async {
                Navigator.pop(context);
                await _pickImage(ImageSource.gallery);
              },
            ),
            if (_localImagePath != null && _localImagePath!.isNotEmpty)
              _buildPhotoOption(
                icon: Icons.delete_outline,
                label: 'Remove Photo',
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _localImagePath = null);
                },
                isDestructive: true,
              ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotoOption({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool isDestructive = false,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Icon(
              icon,
              color: isDestructive ? appColor(0xFFD44C47) : appColor(0xFF787774),
              size: 22,
            ),
            const SizedBox(width: 14),
            Text(
              label,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: isDestructive ? appColor(0xFFD44C47) : appColor(0xFF2E2D32),
              ),
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _buildInputDecoration([String? label]) {
    return InputDecoration(
      labelText: label,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      filled: true,
      fillColor: kAppCardWhite,
      labelStyle: TextStyle(fontSize: 17, color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600),
      floatingLabelStyle: TextStyle(fontSize: 17, color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: appSurface(0xFFC7C7CC)),
      ),
    );
  }

  Future<void> _saveKit() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      final db = DatabaseService();
      final litters = await db.getLitters();
      final litterIndex = litters.indexWhere((l) => l.id == widget.litter.id);
      if (litterIndex != -1) {
        final currentLitter = litters[litterIndex];
        List<Kit> kitsList = List<Kit>.from(currentLitter.kits);
        if (kitsList.isEmpty && currentLitter.missedLitter != true) {
          final count = (currentLitter.aliveKits != null && currentLitter.aliveKits! > 0)
              ? currentLitter.aliveKits!
              : ((currentLitter.totalKits != null && currentLitter.totalKits! > 0)
                  ? currentLitter.totalKits!
                  : 0);
          kitsList = List.generate(
            count,
            (i) => Kit(
              id: 'K-${i + 1}',
              sex: 'U',
              color: 'Unknown',
              weight: 0.0,
              status: currentLitter.status.toLowerCase() == 'weaned' ? 'Weaned' : 'Nursing',
            ),
          );
        }

        final double lbsVal = double.tryParse(_lbsController.text.trim()) ?? 0.0;
        final double ozVal = double.tryParse(_ozController.text.trim()) ?? 0.0;
        final double weightVal = lbsVal + (ozVal / 16.0);
        final String? nameVal = _nameController.text.trim().isNotEmpty
            ? _nameController.text.trim()
            : null;
        final String colorVal = _colorController.text.trim().isNotEmpty
            ? _colorController.text.trim()
            : 'Unknown';
        final String? notesVal = _notesController.text.trim().isNotEmpty
            ? _notesController.text.trim()
            : null;

        // Preserve any foster tag in details (e.g. "Fostered to Luna" or "Fostered from Bella")
        String? combinedDetails = notesVal;
        final origDetails = widget.kit.details ?? '';
        final fosterTagMatch = RegExp(r'Fostered (from|to) [^\n•]+', caseSensitive: false).firstMatch(origDetails);
        if (fosterTagMatch != null) {
          final fosterTag = fosterTagMatch.group(0)!.trim();
          combinedDetails = (notesVal != null && notesVal.isNotEmpty)
              ? '$fosterTag • $notesVal'
              : fosterTag;
        }

        final targetId = widget.kit.id.trim().toLowerCase();
        final targetNum = widget.kit.id.replaceAll(RegExp(r'[^0-9]'), '');
        bool updated = false;
        final updatedKits = kitsList.map<Kit>((k) {
          final kId = k.id.trim().toLowerCase();
          final kNum = k.id.replaceAll(RegExp(r'[^0-9]'), '');
          final bool isExactId = kId == targetId;
          final bool isNumericMatch = (kId.startsWith('k-') || RegExp(r'^\d+$').hasMatch(kId)) &&
              (targetId.startsWith('k-') || RegExp(r'^\d+$').hasMatch(targetId)) &&
              kNum.isNotEmpty && targetNum.isNotEmpty && kNum == targetNum;
          if ((isExactId || isNumericMatch) && !updated) {
            updated = true;
            String? kitDetails = combinedDetails;
            final kFosterMatch = RegExp(r'Fostered (from|to) [^\n•]+', caseSensitive: false).firstMatch(k.details ?? '');
            if (kFosterMatch != null) {
              final fTag = kFosterMatch.group(0)!.trim();
              kitDetails = (notesVal != null && notesVal.isNotEmpty)
                  ? '$fTag • $notesVal'
                  : fTag;
            }
            return k.copyWith(
              name: nameVal,
              sex: _selectedSex,
              color: colorVal,
              weight: weightVal,
              details: kitDetails,
              imagePath: _localImagePath,
            );
          }
          return k;
        }).toList();

        if (!updated) {
          updatedKits.add(widget.kit.copyWith(
            name: nameVal,
            sex: _selectedSex,
            color: colorVal,
            weight: weightVal,
            details: combinedDetails,
            imagePath: _localImagePath,
          ));
        }

        final updatedLitter = currentLitter.copyWith(kits: updatedKits);
        await db.updateLitter(updatedLitter);

        // Synchronize updates with counterpart foster kit if fostered
        await db.syncFosterKitEdit(
          widget.litter.id,
          widget.kit.copyWith(
            name: nameVal,
            sex: _selectedSex,
            color: colorVal,
            weight: weightVal,
            details: combinedDetails,
            imagePath: _localImagePath,
          ),
        );

        // Update corresponding finance transaction if this kit has one
        final existingTxn = await db.getTransactionForKit(widget.litter.id, widget.kit.id.toString());
        if (existingTxn != null) {
          final updatedTxn = existingTxn.copyWith(
            kitColor: colorVal,
            kitSex: _selectedSex,
            notes: notesVal ?? existingTxn.notes,
          );
          await db.updateTransaction(updatedTxn);
        }

        widget.onSaved();
      }

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Kit details updated'),
            backgroundColor: appSurface(0xFF7B6BA0),
            behavior: SnackBarBehavior.floating,
            duration: Duration(milliseconds: 800),
          ),
        );
      }
    } catch (e) {
      setState(() => _isSaving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 800),content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Widget _buildSexOption(String value, String label, IconData? icon, Color activeColor) {
    final bool isSelected = _selectedSex == value;
    return InkWell(
      onTap: () => setState(() => _selectedSex = value),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: isSelected ? activeColor : kAppCardWhite,
          border: Border.all(color: isSelected ? activeColor : appSurface(0xFFC7C7CC)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                color: isSelected ? Colors.white : appColor(0xFF4F4F56),
                size: 18,
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: isSelected ? Colors.white : appColor(0xFF4F4F56),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Color saveColor = _selectedSex == 'F'
        ? appColor(0xFFEC4899)
        : (_selectedSex == 'M' ? appColor(0xFF2E7BB5) : appColor(0xFF7B6BA0));

    return Scaffold(
      backgroundColor: appSurface(0xFFF1ECF7), // Purple page background matching Add New Rabbit
      appBar: AppBar(
        backgroundColor: appSurface(0xFFE6BEFE), // Top bar purple matching Add New Rabbit
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.close, color: appColor(0xFF4F4F56)),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Edit Kit Details',
          style: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 18),
        ),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : _saveKit,
            child: Text(
              'SAVE',
              style: TextStyle(
                color: _isSaving ? Colors.grey : saveColor,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Gender Selection (Buck / Doe / Unsexed) - Unsexed without logo to prevent overflow
            Row(
              children: [
                Expanded(child: _buildSexOption('M', 'Buck', Icons.male, appColor(0xFF2E7BB5))),
                const SizedBox(width: 8),
                Expanded(child: _buildSexOption('F', 'Doe', Icons.female, appColor(0xFFEC4899))),
                const SizedBox(width: 8),
                Expanded(child: _buildSexOption('U', 'Unsexed', null, appColor(0xFF7B6BA0))),
              ],
            ),
            const SizedBox(height: 20),

            // 2. Profile picture circular section with camera badge like Add New Rabbit page
            Center(
              child: Column(
                children: [
                  GestureDetector(
                    onTap: _showImagePickerOptions,
                    child: Stack(
                      children: [
                        DarkModeGuard(child: Container(
                          width: 100,
                          height: 100,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: appSurface(0xFFF7F7F5),
                            border: Border.all(
                              color: saveColor,
                              width: 3,
                            ),
                            image: _localImagePath != null && _localImagePath!.isNotEmpty
                                ? DecorationImage(
                                    image: FileImage(File(_localImagePath!)),
                                    fit: BoxFit.cover,
                                  )
                                : null,
                          ),
                          child: _localImagePath == null || _localImagePath!.isEmpty
                              ? Icon(
                                  _selectedSex == 'F'
                                      ? Icons.female
                                      : (_selectedSex == 'M' ? Icons.male : Icons.pets),
                                  size: 50,
                                  color: saveColor,
                                 )
                              : null,
                        )),
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: saveColor,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                            child: const Icon(
                              Icons.camera_alt,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _showImagePickerOptions,
                    child: Text(
                      _localImagePath != null && _localImagePath!.isNotEmpty ? 'Change Photo' : 'Add Photo',
                      style: TextStyle(
                        color: saveColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 3. Name field (Box with text in top left corner) for Birth Certificate / Pedigree
            TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              style: const TextStyle(fontSize: 17),
              decoration: _buildInputDecoration('Name').copyWith(
                hintText: 'Enter name for Birth Certificate / Pedigree',
                hintStyle: TextStyle(fontSize: 15, color: appColor(0xFFCCCBC8)),
              ),
            ),
            const SizedBox(height: 12),

            // 4. Color Autocomplete (Box with text in top left corner + X clear button)
            Autocomplete<String>(
              optionsBuilder: (TextEditingValue textEditingValue) {
                final colors = SettingsService.instance.colors;
                if (textEditingValue.text.isEmpty) return colors;
                return colors.where((c) => c.toLowerCase().contains(textEditingValue.text.toLowerCase()));
              },
              initialValue: TextEditingValue(text: _colorController.text),
              fieldViewBuilder: (context, controller, focusNode, onSubmitted) {
                controller.addListener(() {
                  _colorController.text = controller.text;
                });
                return AnimatedBuilder(
                  animation: controller,
                  builder: (context, _) {
                    return TextField(
                      controller: controller,
                      focusNode: focusNode,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(fontSize: 17),
                      decoration: _buildInputDecoration('Color').copyWith(
                        suffixIcon: controller.text.isNotEmpty
                            ? IconButton(
                                icon: Icon(Icons.close, size: 18, color: appColor(0xFF8E8E93)),
                                splashRadius: 18,
                                onPressed: () {
                                  controller.clear();
                                  _colorController.clear();
                                  focusNode.unfocus();
                                },
                              )
                            : null,
                      ),
                    );
                  },
                );
              },
              onSelected: (String color) {
                _colorController.text = color;
              },
            ),
            const SizedBox(height: 12),

            // 5. Weight field (2 boxes: lbs and oz with clean labels and very light grey unit suffixes)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _lbsController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: false),
                    style: const TextStyle(fontSize: 17),
                    decoration: _buildInputDecoration('Weight').copyWith(
                      suffixText: 'lbs',
                      suffixStyle: TextStyle(fontSize: 14, color: appColor(0xFFC7C7CC), fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _ozController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(fontSize: 17),
                    decoration: _buildInputDecoration(null).copyWith(
                      suffixText: 'oz',
                      suffixStyle: TextStyle(fontSize: 14, color: appColor(0xFFC7C7CC), fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 6. Notes field (Box with text in top left corner, no inner hint text)
            TextField(
              controller: _notesController,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 17),
              decoration: _buildInputDecoration('Notes'),
            ),
          ],
        ),
      ),
    );
  }
}

