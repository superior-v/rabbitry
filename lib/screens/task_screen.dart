import '../utils/capitalize_first_formatter.dart';
import 'package:flutter/material.dart';
import '../services/appearance_service.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'dart:io';
import '../services/database_service.dart';
import '../services/settings_service.dart';
import '../services/format_utils.dart';
import '../models/rabbit.dart';
import '../services/notification_service.dart';
import '../widgets/modals/log_weight_modal.dart';
import '../widgets/modals/confirm_pregnancy_modal.dart';
import '../widgets/modals/log_birth_modal.dart';
import '../widgets/modals/wean_litter_modal.dart';
import '../widgets/modals/move_cage_modal.dart';
import '../widgets/modals/archive_modal.dart';
import '../models/transaction.dart' as finance_model;
import 'home_dashboard_screen.dart';
import 'package:intl/intl.dart';
import '../widgets/modals/log_breeding_modal.dart';
import '../widgets/modals/future_breeding_plan_modal.dart';
import '../widgets/modals/rabbit_picker_modal.dart';
import '../widgets/purple_dialog.dart';

// Primary color constant for theme (mapping to the premium palette)
Color get kPrimary => kLilacDeep;
Color get kSuccess => appColor(0xFF4CAF50);
Color get kError => appColor(0xFFD94452);
Color get kTaskHeaderPurple => appSurface(0xFFE6BEFE);
Color get kTaskPageBg => appSurface(0xFFEEDAFF); // Lilac purple page background matching TaskColor+notepad.jpg

class TaskScreen extends StatefulWidget {
  final VoidCallback? onScheduleAdded;
  const TaskScreen({Key? key, this.onScheduleAdded}) : super(key: key);

  @override
  TaskScreenState createState() => TaskScreenState();
}

class TaskScreenState extends State<TaskScreen> {
  final DatabaseService _db = DatabaseService();
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _notePadController = TextEditingController();

  void scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0.0);
    }
  }

  @override
  void dispose() {
    SettingsService.instance.setTaskNotes(_notePadController.text);
    _scrollController.dispose();
    _notePadController.dispose();
    super.dispose();
  }

  String _selectedCategory = 'Task'; // Matches top grey bar: Task, Breeding Plan, Wait List, Note Pad, Contacts
  String _breedFilter = 'All';
  String _taskCategoryFilter = 'All';
  String _searchQuery = '';
  Set<int> _ignoredTasks = {};
  Set<String> _expandedGroups = {};
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _showToday = true;
  bool _showUpcoming = false;
  bool _showArchive = true;

  List<Map<String, dynamic>> _todayTasks = [];
  List<Map<String, dynamic>> _upcomingTasks = [];
  List<String> _availableBreeds = [];
  Map<String, String> _rabbitBreedMap = {};

  int _activeLitters = 0;
  int _breederCount = 0;
  int _growOutCount = 0;
  List<Map<String, dynamic>> _contacts = [];
  List<Map<String, dynamic>> _breedingPlans = [];
  List<Map<String, dynamic>> _waitlist = [];
  List<Rabbit> _allDoes = [];
  Map<String, DateTime> _doeAvailableDateMap = {};
  Map<String, String> _rabbitNameMap = {};
  Map<String, Rabbit> _rabbitMap = {};
  DateTime _breedingShowDate = DateTime(DateTime.now().year + 1, 1, 1);

  @override
  void initState() {
    super.initState();
    _notePadController.text = SettingsService.instance.taskNotes;
    _initTasks();
  }

  Future<void> _initTasks() async {
    if (!_hasLoadedOnce) setState(() => _isLoading = true);
    try {
      await _db.cleanupCompletedScheduledTasks();
    } catch (e) {}
    try {
      await _db.backfillMissingPipelineTasks();
    } catch (e) {}
    await _loadScheduledTasks();
    await _loadStats();
    await _loadContacts();
    await _loadBreedingPlans();
    await _loadWaitlist();
    if (mounted)
      setState(() {
        _isLoading = false;
        _hasLoadedOnce = true;
      });
  }

  // Public method called from HomeDashboardScreen when Task tab is tapped
  Future<void> refresh() async {
    // Move recurring tasks ticked on an earlier day to their next date
    try {
      await _db.cleanupCompletedScheduledTasks();
    } catch (_) {}
    await _loadScheduledTasks();
    await _loadStats();
    await _loadContacts();
    await _loadBreedingPlans();
    await _loadWaitlist();
  }

  Future<void> _loadContacts() async {
    try {
      final contacts = await _db.getAllContacts();
      if (mounted) setState(() => _contacts = contacts);
    } catch (e) {}
  }

  Future<void> _loadWaitlist() async {
    try {
      final waitlist = await _db.getAllWaitlist();
      if (mounted) setState(() => _waitlist = waitlist);
    } catch (e) {}
  }

  Future<void> _loadBreedingPlans() async {
    try {
      final allRabbits = await _db.getAllRabbits();
      final rabbitMap = {for (final r in allRabbits) r.id: r};
      final plans = await _db.getAllBreedingPlans();
      final litters = await _db.getLitters();
      final does = allRabbits.where((r) => r.type == RabbitType.doe && r.status != RabbitStatus.archived).toList();

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final dateMap = <String, DateTime>{};

      final rebreedDays = SettingsService.instance.rebreedDays > 0 ? SettingsService.instance.rebreedDays : 28;
      final gestationDays = SettingsService.instance.gestationDays > 0 ? SettingsService.instance.gestationDays : 31;

      final db = await _db.database;
      final openTasks = await db.query('tasks', where: 'completed != 1');
      final openTasksByRabbit = <String, List<Map<String, dynamic>>>{};
      for (final t in openTasks) {
        final rId = t['rabbitId']?.toString();
        if (rId != null && rId.isNotEmpty) {
          openTasksByRabbit.putIfAbsent(rId, () => []).add(t);
        }
      }

      for (final doe in does) {
        DateTime availableDate = today;
        final doeTasks = openTasksByRabbit[doe.id] ?? [];

        // 1. Quarantine Bunny: Immediately after the number of quarantine date chosen
        if (doe.status == RabbitStatus.quarantine || (doe.quarantineEndDate != null && doe.quarantineEndDate!.isAfter(today))) {
          if (doe.quarantineEndDate != null) {
            availableDate = doe.quarantineEndDate!;
          } else {
            final qTask = doeTasks.where((t) => t['taskType'] == 'quarantine_end').firstOrNull;
            if (qTask != null && qTask['dueDate'] != null) {
              final d = DateTime.tryParse(qTask['dueDate'].toString());
              if (d != null) availableDate = d;
            } else if (doe.quarantineStartDate != null) {
              availableDate = doe.quarantineStartDate!.add(const Duration(days: 14));
            } else {
              availableDate = today;
            }
          }
        }
        // 2. Bred / Pregnant Does / Due to Kindle
        // (Evaluated BEFORE nursing because a doe can be bred while still having a nursing litter!)
        // Date of her most recent litter (the doe's own kindleDate is cleared
        // when a birth is logged, so it cannot be used for this).
        DateTime? lastLitterDate = doe.kindleDate;
        for (final l in litters) {
          if (l.doeId != doe.id) continue;
          final d = l.kindleDate ?? l.dob;
          if (lastLitterDate == null || d.isAfter(lastLitterDate)) lastLitterDate = d;
        }
        // A breeding is only "current" if no litter has been born from it yet.
        final bool hasRecentBreeding = doe.lastBreedDate != null &&
            (lastLitterDate == null || doe.lastBreedDate!.isAfter(lastLitterDate));
        final bool hasActiveDueDate = doe.dueDate != null &&
            (doe.lastBreedDate == null || hasRecentBreeding) &&
            (lastLitterDate == null || doe.dueDate!.isAfter(lastLitterDate));
        final bool hasKindleTask = doeTasks.any((t) {
          final type = (t['taskType'] ?? '').toString().toLowerCase();
          final title = (t['title'] ?? '').toString().toLowerCase();
          return type == 'kindle' || type == 'nest_box' || type == 'palpate' || title.contains('kindle') || title.contains('nest box');
        });

        // Litters of this doe that still have live kits in the nest
        final liveLitters = litters.where((l) {
          if (l.doeId != doe.id || l.missedLitter == true) return false;
          final st = l.status.toLowerCase();
          if (st != 'nursing' && st != 'active') return false;
          if (l.kits.isNotEmpty) {
            return l.kits.any((k) {
              final ks = k.status.toLowerCase().trim();
              return ks != 'dead' && ks != 'died' && ks != 'deceased' && ks != 'cull' && ks != 'culled' &&
                  ks != 'sold' && ks != 'butchered' && ks != 'fostered';
            });
          }
          return (l.aliveKits ?? 0) > 0;
        }).toList();

        // A leftover kindle / nest box task only counts while a breeding is still current
        final bool kindleTaskIsCurrent =
            hasKindleTask && (doe.lastBreedDate == null || hasRecentBreeding);

        if (doe.status == RabbitStatus.pregnant ||
            doe.status == RabbitStatus.palpateDue ||
            kindleTaskIsCurrent ||
            hasActiveDueDate ||
            hasRecentBreeding) {
          DateTime expectedKindle;
          if (doe.dueDate != null) {
            expectedKindle = doe.dueDate!;
          } else if (doe.lastBreedDate != null) {
            expectedKindle = doe.lastBreedDate!.add(Duration(days: gestationDays));
          } else {
            final kindleTask = doeTasks.where((t) {
              final type = (t['taskType'] ?? '').toString().toLowerCase();
              final title = (t['title'] ?? '').toString().toLowerCase();
              return type == 'kindle' || title.contains('kindle');
            }).firstOrNull;
            if (kindleTask != null && kindleTask['dueDate'] != null) {
              final d = DateTime.tryParse(kindleTask['dueDate'].toString());
              expectedKindle = d ?? today;
            } else {
              expectedKindle = today;
            }
          }

          // If expected kindle date is today or already passed (doe is due today or overdue to kindle),
          // her kindle occurs now/today
          DateTime effectiveKindle = DateTime(expectedKindle.year, expectedKindle.month, expectedKindle.day);
          if (effectiveKindle.isBefore(today)) {
            effectiveKindle = today;
          }
          // Available rebreedDays (e.g. 28 days) after kindle
          availableDate = effectiveKindle.add(Duration(days: rebreedDays));
        }
        // 3. Nursing Does: rebreedDays after their kindle date from the current breeding
        // (only when kits are actually alive - a doe whose litter all died is Open = Today)
        else if (liveLitters.isNotEmpty) {
          final doeLitters = List.of(liveLitters);
          doeLitters.sort((a, b) {
            final dateA = a.kindleDate ?? a.dob ?? DateTime(2000);
            final dateB = b.kindleDate ?? b.dob ?? DateTime(2000);
            return dateB.compareTo(dateA);
          });
          final activeNursingLitter = doeLitters.firstOrNull;
          final kindleDate = activeNursingLitter?.kindleDate ?? activeNursingLitter?.dob ?? doe.kindleDate;

          if (kindleDate != null) {
            final kDay = DateTime(kindleDate.year, kindleDate.month, kindleDate.day);
            availableDate = kDay.add(Duration(days: rebreedDays));
          } else if (doe.updatedAt != null) {
            final uDay = DateTime(doe.updatedAt.year, doe.updatedAt.month, doe.updatedAt.day);
            availableDate = uDay.add(Duration(days: rebreedDays));
          } else {
            availableDate = today.add(Duration(days: rebreedDays));
          }
        }
        // 4. Resting Does
        else if (doe.status == RabbitStatus.resting) {
          final openBreedTask = doeTasks.where((t) => (t['taskType'] == 'open_breeding' || t['taskType'] == 'resting')).firstOrNull;
          if (openBreedTask != null && openBreedTask['dueDate'] != null) {
            final d = DateTime.tryParse(openBreedTask['dueDate'].toString());
            if (d != null) availableDate = d;
          } else {
            final refDate = doe.updatedAt ?? today;
            availableDate = refDate.add(Duration(days: rebreedDays));
          }
        }
        // 5. Open Does: Immediate .. i.e Today
        else {
          availableDate = today;
        }

        dateMap[doe.id] = availableDate;
      }

      if (mounted) {
        setState(() {
          _rabbitMap = rabbitMap;
          _breedingPlans = plans;
          _allDoes = does;
          _doeAvailableDateMap = dateMap;
        });
      }
    } catch (e) {
      print('Error loading breeding plans: $e');
    }
  }

  Future<void> _loadStats() async {
    try {
      final litters = await _db.getLitters();
      final rabbits = await _db.getAllRabbits();
      if (mounted)
        setState(() {
          _activeLitters = litters.where((l) => l.status == 'Nursing' || l.status == 'nursing' || l.status == 'Weaned' || l.status == 'weaned').length;
          _breederCount = rabbits.where((r) => (r.type == RabbitType.doe || r.type == RabbitType.buck) && r.status != RabbitStatus.archived).length;
          _growOutCount = rabbits.where((r) => r.status == RabbitStatus.growout).length;
        });
    } catch (e) {}
  }

  Future<void> _loadScheduledTasks() async {
    try {
      final allRabbits = await _db.getAllRabbits();
      _rabbitMap = {for (final r in allRabbits) r.id: r};
      final breedMap = <String, String>{};
      final breedSet = <String>{};
      for (final r in allRabbits) {
        if (r.breed.isNotEmpty) {
          breedMap[r.id] = r.breed;
          breedSet.add(r.breed);
        }
      }
      _rabbitBreedMap = breedMap;
      _rabbitNameMap = {
        for (final r in allRabbits)
          r.id: (r.breederPrefix != null && r.breederPrefix!.trim().isNotEmpty)
              ? '${r.breederPrefix!.trim()} ${r.name.trim()}'
              : r.name.trim()
      };
      _availableBreeds = breedSet.toList()..sort();

      final today = await _db.getTasksDueToday();
      final upcoming = await _db.getUpcomingScheduledTasks();
      List<Map<String, dynamic>> pipelineToday = [];
      List<Map<String, dynamic>> pipelineUpcoming = [];
      try {
        pipelineToday = await _db.getPipelineTasksDueToday();
        pipelineUpcoming = await _db.getUpcomingPipelineTasks();
      } catch (e) {}

      _enrichTasksWithBreed(today);
      _enrichTasksWithBreed(upcoming);
      _enrichTasksWithBreed(pipelineToday);
      _enrichTasksWithBreed(pipelineUpcoming);

      final mergedToday = [
        ...today,
        ...pipelineToday
      ];
      mergedToday.sort((a, b) {
        final aDate = DateTime.tryParse(a['dueDate'] ?? '') ?? DateTime.now();
        final bDate = DateTime.tryParse(b['dueDate'] ?? '') ?? DateTime.now();
        return aDate.compareTo(bDate);
      });

      final mergedUpcoming = [
        ...upcoming,
        ...pipelineUpcoming
      ];
      mergedUpcoming.sort((a, b) {
        final aDate = DateTime.tryParse(a['dueDate'] ?? '') ?? DateTime.now();
        final bDate = DateTime.tryParse(b['dueDate'] ?? '') ?? DateTime.now();
        return aDate.compareTo(bDate);
      });

      if (mounted) {
        setState(() {
          _todayTasks = mergedToday;
          _upcomingTasks = mergedUpcoming;
        });
      }

      // Update daily digest notifications with latest task counts
      NotificationService.instance.scheduleDailyDigest().catchError((e) {
        print('🔔 Error updating daily digest from task_screen: $e');
      });
    } catch (e) {}
  }

  void _enrichTasksWithBreed(List<Map<String, dynamic>> tasks) {
    for (var task in tasks) {
      final rabbitId = task['rabbitId']?.toString();
      if (rabbitId != null && _rabbitBreedMap.containsKey(rabbitId)) {
        task['breed'] = _rabbitBreedMap[rabbitId];
        continue;
      }
      final entities = task['linkedEntities'];
      if (entities is List && entities.isNotEmpty) {
        for (var e in entities) {
          if (e is Map) {
            final eId = e['id']?.toString();
            if (eId != null && _rabbitBreedMap.containsKey(eId)) {
              task['breed'] = _rabbitBreedMap[eId];
              break;
            }
          }
        }
      }
    }
  }

  // #12: Skip finance popup for Reproduction/Pregnancy tasks
  static const _noCostCategories = {
    'Reproduction',
    'Pregnancy',
    'Kindling',
    'Mating',
    'Weaning',
    'reproduction',
    'pregnancy'
  };
  static const _noCostTypes = {
    'palpation',
    'nestbox',
    'nesting',
    'kindle',
    'birth',
    'wean',
    'mating',
    'open_breeding'
  };

  Future<void> _showTaskCostDialog(Map<String, dynamic> task) async {
    final isPipeline = task['isPipelineTask'] == true;

    // Manual (scheduled) tasks should complete directly without asking for cost.
    if (!isPipeline) {
      await _completeTaskDirect(task);
      return;
    }

    final taskCategory = task['category']?.toString();
    final taskType = task['taskType']?.toString();

    // Skip cost dialog for reproduction-type tasks or specific pipeline types
    if ((taskCategory != null && _noCostCategories.contains(taskCategory)) || (taskType != null && _noCostTypes.contains(taskType))) {
      await _completeTaskDirect(task);
      return;
    }

    final costController = TextEditingController();
    final taskTitle = task['title']?.toString() ?? task['name']?.toString() ?? 'Task';
    final rabbitId = task['rabbitId']?.toString();

    finance_model.TransactionType selectedType = finance_model.TransactionType.expense;

    final result = await showDialog<Map<String, dynamic>?>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: (selectedType == finance_model.TransactionType.income ? kSuccess : kPrimary).withOpacity(0.1), borderRadius: BorderRadius.circular(12)),
              child: Icon(selectedType == finance_model.TransactionType.income ? Icons.add_chart_rounded : Icons.check_circle_outline, color: selectedType == finance_model.TransactionType.income ? kSuccess : kPrimary, size: 20),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Text('Complete Task', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
          ]),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(taskTitle, style: TextStyle(fontSize: 14, color: appColor(0xFF787774))),
            const SizedBox(height: 20),

            // Toggle for Income/Expense
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: kNeutral100,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setDialogState(() => selectedType = finance_model.TransactionType.expense),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: selectedType == finance_model.TransactionType.expense ? kAppCardWhite : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: selectedType == finance_model.TransactionType.expense
                              ? [
                                  BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 4, offset: const Offset(0, 2))
                                ]
                              : [],
                        ),
                        child: Text('Expense', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: selectedType == finance_model.TransactionType.expense ? kPrimary : kNeutral500)),
                      ),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setDialogState(() => selectedType = finance_model.TransactionType.income),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: selectedType == finance_model.TransactionType.income ? kAppCardWhite : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: selectedType == finance_model.TransactionType.income
                              ? [
                                  BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 4, offset: const Offset(0, 2))
                                ]
                              : [],
                        ),
                        child: Text('Income', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: selectedType == finance_model.TransactionType.income ? kSuccess : kNeutral500)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            Text(selectedType == finance_model.TransactionType.income ? 'Amount received?' : 'Any cost spent?', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            TextField(
              controller: costController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              autofocus: true,
              decoration: InputDecoration(
                hintText: '0.00',
                prefixText: '${FormatUtils.currencySymbol}',
                prefixStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: selectedType == finance_model.TransactionType.income ? kSuccess : kPrimary, width: 2)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              ),
            ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, {
                      'amount': 0.0,
                      'type': selectedType
                    }),
                child: Text('No Amount', style: TextStyle(color: appColor(0xFF787774)))),
            ElevatedButton(
              onPressed: () {
                final amount = double.tryParse(costController.text) ?? 0.0;
                Navigator.pop(ctx, {
                  'amount': amount,
                  'type': selectedType
                });
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: selectedType == finance_model.TransactionType.income ? kSuccess : kPrimary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                elevation: 0,
              ),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (result == null) return;
    final amount = result['amount'] as double;
    final type = result['type'] as finance_model.TransactionType;
    final isPageReloadNeeded = amount > 0;

    final taskTitle2 = task['title']?.toString() ?? task['name']?.toString() ?? 'Task';

    if (isPipeline) {
      final taskId = task['id']?.toString();
      if (taskId != null) {
        if (amount > 0) {
          await _db.completeTaskWithCost(taskId, amount, rabbitId, taskTitle: taskTitle2, taskCategory: taskCategory, type: type);
        } else {
          await _db.completeTask(taskId);
        }
      }
    } else {
      final taskId = task['id'] as int?;
      if (taskId == null) return;
      if (amount > 0) {
        await _db.markScheduledTaskCompletedWithCost(taskId, amount, taskTitle: taskTitle2, taskCategory: taskCategory, rabbitId: rabbitId, type: type);
      } else {
        await _db.markScheduledTaskCompleted(taskId);
      }
    }
    await _loadScheduledTasks();
    await _loadStats();
  }

  Future<void> _completeTaskDirect(Map<String, dynamic> task) async {
    final isPipeline = task['isPipelineTask'] == true;
    if (isPipeline) {
      final taskId = task['id']?.toString();
      if (taskId != null) await _db.completeTask(taskId);
    } else {
      final taskId = task['id'] as int?;
      if (taskId != null) await _db.markScheduledTaskCompleted(taskId);
    }
    await _loadScheduledTasks();
    await _loadStats();
  }

  Future<void> _handleTaskComplete(Map<String, dynamic> task, {bool reload = true}) async {
    await _showTaskCostDialog(task);
  }

  Future<void> _handleTaskUncomplete(Map<String, dynamic> task, {bool reload = true}) async {
    final isPipeline = task['isPipelineTask'] == true;
    if (isPipeline) {
      final taskId = task['id']?.toString();
      if (taskId != null) {
        final db = await _db.database;
        await db.update(
            'tasks',
            {
              'completed': 0,
              'completedAt': null
            },
            where: 'id = ?',
            whereArgs: [
              taskId
            ]);
      }
    } else {
      final taskId = task['id'] as int?;
      if (taskId == null) return;
      await _db.unmarkScheduledTaskCompleted(taskId);
    }
    if (reload) {
      await _loadScheduledTasks();
      await _loadStats();
    }
  }

  void _handleTaskIgnore(dynamic taskId) {
    if (taskId == null) return;
    final trackId = taskId is int ? taskId : taskId.hashCode;
    setState(() {
      if (_ignoredTasks.contains(trackId))
        _ignoredTasks.remove(trackId);
      else
        _ignoredTasks.add(trackId);
    });
  }

  Future<void> _handleTaskTap(String? taskType, String? rabbitId, String title) async {
    if (taskType == null) return;
    Rabbit? rabbit;
    if (rabbitId != null) {
      rabbit = await _db.getRabbit(rabbitId);
      if (rabbit == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Rabbit not found'), backgroundColor: appSurface(0xFFD44C47)));
        return;
      }
    }

    switch (taskType) {
      case 'weight':
        if (rabbit != null)
          showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (context) => LogWeightModal(
                  rabbit: rabbit!,
                  onComplete: () {
                    refresh();
                  }));
        break;
      case 'palpation':
        if (rabbit != null)
          showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              enableDrag: false,
              backgroundColor: Colors.transparent,
              builder: (context) => ConfirmPregnancyModal(
                  doe: rabbit!,
                  onComplete: () {
                    refresh();
                  }));
        break;
      case 'nesting':
        if (rabbit != null)
          showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (context) => MoveCageModal(
                  rabbit: rabbit!,
                  onComplete: () {
                    refresh();
                  }));
        break;
      case 'kindle':
      case 'birth':
        if (rabbit != null)
          showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              enableDrag: false,
              backgroundColor: Colors.transparent,
              builder: (context) => LogBirthModal(
                  doe: rabbit!,
                  onComplete: () {
                    refresh();
                  }));
        break;
      case 'wean':
        if (rabbit != null)
          showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (context) => WeanLitterModal(
                  doe: rabbit!,
                  onComplete: () {
                    refresh();
                  }));
        break;
      case 'butcher':
        if (rabbit != null)
          showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (context) => ArchiveModal(
                  rabbit: rabbit!,
                  onComplete: () {
                    refresh();
                  }));
        break;
      default:
        break;
    }
  }

  int _getFilteredTodayTasksCount() {
    int count = 0;
    for (var task in _todayTasks) {
      if (task['completedAt'] != null) continue;
      if (task['completedAt'] != null && SettingsService.instance.autoRemoveCompletedTasks) continue;
      if (_shouldShowCategory(task['category'] ?? 'Operations') && _shouldShowBreed(task['breed']?.toString()) && _matchesSearch(task['name'] ?? task['task'] ?? 'Task', null, _getTaskLocation(task))) {
        count++;
      }
    }
    return count;
  }

  int _getFilteredUpcomingTasksCount() {
    int count = 0;
    for (var task in _upcomingTasks) {
      if (task['completedAt'] != null) continue;
      if (task['completedAt'] != null && SettingsService.instance.autoRemoveCompletedTasks) continue;
      if (_shouldShowCategory(task['category'] ?? 'Operations') && _shouldShowBreed(task['breed']?.toString()) && _matchesSearch(task['name'] ?? task['task'] ?? 'Task', null, _getTaskLocation(task))) {
        count++;
      }
    }
    return count;
  }

  bool _isFilterActive() => _taskCategoryFilter != 'All' || _breedFilter != 'All' || _searchQuery.isNotEmpty;

  bool _shouldShowCategory(String? taskCategory) {
    if (_taskCategoryFilter == 'All') return true;
    final cat = (taskCategory ?? '').trim().toLowerCase();
    switch (_taskCategoryFilter) {
      case 'Breeding':
        return [
          'breeding',
          'mating',
          'kindling',
          'weaning',
          'pregnancy',
          'reproduction',
          'birth',
          'palpation',
          'nestbox',
          'open_breeding'
        ].contains(cat) || cat.contains('breed');
      case 'Health':
        return [
          'medical',
          'health',
          'weight',
          'quarantine',
          'quarantine_end',
          'nail trim'
        ].contains(cat) || cat.contains('health') || cat.contains('med');
      case 'Operations':
        return [
          'housing',
          'operations',
          'butchering',
          'butcher',
          'maintenance',
          'husbandry',
          'cage'
        ].contains(cat) || cat.contains('operat');
      case 'Custom':
        return cat == 'custom' ||
            cat == 'other' ||
            cat == 'general' ||
            (![
              'medical', 'health', 'weight', 'quarantine', 'quarantine_end', 'nail trim',
              'housing', 'operations', 'butchering', 'butcher', 'maintenance', 'husbandry', 'cage',
              'breeding', 'mating', 'kindling', 'weaning', 'pregnancy', 'reproduction', 'birth', 'palpation', 'nestbox', 'open_breeding'
            ].contains(cat) && !cat.contains('health') && !cat.contains('breed') && !cat.contains('operat'));
      default:
        return cat == _taskCategoryFilter.toLowerCase();
    }
  }

  bool _shouldShowBreed(String? breed) {
    if (_breedFilter == 'All') return true;
    if (breed == null) return false;
    return breed.trim().toLowerCase() == _breedFilter.trim().toLowerCase();
  }

  bool _matchesSearch(String title, String? breed, String? location) {
    if (_searchQuery.isEmpty) return true;
    final query = _searchQuery.toLowerCase();
    return title.toLowerCase().contains(query) || (breed?.toLowerCase().contains(query) ?? false) || (location?.toLowerCase().contains(query) ?? false);
  }

  String _getTaskLocation(Map<String, dynamic> task) {
    if (task['linkType'] == 'unlinked') return 'Unlinked';
    final entities = task['linkedEntities'];
    if (entities is List && entities.isNotEmpty) {
      final names = entities.map((e) => e is Map ? e['name']?.toString() : null).where((n) => n != null && n.isNotEmpty).toList();
      if (names.isNotEmpty) return names.join(', ');
    }
    final lt = task['linkType']?.toString() ?? '';
    return lt.isEmpty ? 'Unlinked' : lt[0].toUpperCase() + lt.substring(1);
  }

  bool _isTaskOverdue(String? dueDateStr) {
    if (dueDateStr == null) return false;
    final dueDate = DateTime.tryParse(dueDateStr);
    return dueDate != null && dueDate.isBefore(DateTime.now());
  }

  String _formatDueDate(DateTime date) => FormatUtils.formatDateShort(date);

  Color _getCategoryColor(String? cat) {
    return kNeutral100;
  }

  Color _getCategoryTextColor(String? cat) {
    return kNeutral700;
  }

  IconData _getCategoryIcon(String? cat) {
    final c = cat?.toLowerCase() ?? '';
    if ([
      'reproduction',
      'mating',
      'pregnancy'
    ].contains(c)) return PhosphorIcons.heart(PhosphorIconsStyle.duotone);
    if ([
      'kindling',
      'birth'
    ].contains(c)) return PhosphorIcons.baby(PhosphorIconsStyle.duotone);
    if ([
      'health',
      'medical'
    ].contains(c)) return PhosphorIcons.firstAid(PhosphorIconsStyle.duotone);
    if ([
      'weight'
    ].contains(c)) return PhosphorIcons.scales(PhosphorIconsStyle.duotone);
    if ([
      'operations',
      'housing'
    ].contains(c)) return PhosphorIcons.broom(PhosphorIconsStyle.duotone);
    if ([
      'butchering'
    ].contains(c)) return PhosphorIcons.scissors(PhosphorIconsStyle.duotone);
    return PhosphorIcons.clipboardText(PhosphorIconsStyle.duotone);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kTaskPageBg,
      appBar: _buildHeader(),
      body: (_isLoading && !_hasLoadedOnce)
          ? Center(child: CircularProgressIndicator(color: kNeutral700, strokeWidth: 2))
          : Column(
              children: [
                _buildTabs(),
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
                    child: _buildTaskList(),
                  ),
                ),
              ],
            ),
      floatingActionButton: _buildFAB(),
    );
  }

  PreferredSizeWidget _buildHeader() {
    return AppBar(
      backgroundColor: appSurface(0xFFE6BEFE),
      elevation: 0,
      centerTitle: true,
      toolbarHeight: 48,
      leadingWidth: 0,
      automaticallyImplyLeading: false,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(PhosphorIcons.checkSquareOffset(PhosphorIconsStyle.duotone), color: appColor(0xFF4A3477), size: 24),
          const SizedBox(width: 8),
          Text(
            'Tasks',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 20,
              color: appColor(0xFF2C2C2E),
              letterSpacing: -0.3,
            ),
          ),
        ],
      ),
      actions: [
        if (_selectedCategory == 'Task')
          Builder(
            builder: (btnContext) => IconButton(
              icon: Icon(
                PhosphorIconsRegular.funnel,
                size: 22,
                color: appColor(0xFF3A3A3C),
              ),
              tooltip: 'Filter',
              onPressed: () => _showTaskFilterMenu(btnContext),
            ),
          )
        else if (_selectedCategory == 'Breeding Plan')
          PopupMenuButton<String>(
            onSelected: (v) => setState(() => _breedFilter = v),
            offset: const Offset(0, 44),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            elevation: 4,
            icon: Icon(
              PhosphorIconsRegular.funnel,
              size: 22,
              color: appColor(0xFF3A3A3C),
            ),
            itemBuilder: (ctx) => _getUniqueBreeds().map((f) => _buildPopupItem(
              f,
              f,
              _breedFilter.trim().toLowerCase() == f.trim().toLowerCase(),
            )).toList(),
          ),
        IconButton(
          onPressed: () => _showSearchModal(),
          icon: Icon(PhosphorIcons.magnifyingGlass(PhosphorIconsStyle.duotone), color: appColor(0xFF3A3A3C)),
        ),
        const SizedBox(width: 8),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(color: kNeutral300, height: 1),
      ),
    );
  }

  void _showTaskFilterMenu(BuildContext buttonContext) async {
    final RenderBox button = buttonContext.findRenderObject() as RenderBox;
    final RenderBox overlay = Overlay.of(buttonContext).context.findRenderObject() as RenderBox;
    final RelativeRect position = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(Offset(0, button.size.height), ancestor: overlay),
        button.localToGlobal(button.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<String>(
      context: context,
      position: position,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 4,
      items: [
        PopupMenuItem<String>(
          value: 'category',
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.category_outlined, size: 18, color: appColor(0xFF4A3477)),
                  const SizedBox(width: 10),
                  Text(
                    'Category',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: _taskCategoryFilter != 'All' ? FontWeight.w700 : FontWeight.w500,
                      color: appColor(0xFF2C2C2E),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  if (_taskCategoryFilter != 'All')
                    Text(
                      _taskCategoryFilter,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: appColor(0xFF8B5CF6),
                      ),
                    ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 18, color: appColor(0xFF8E8E93)),
                ],
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'breed',
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.pets_outlined, size: 18, color: appColor(0xFF4A3477)),
                  const SizedBox(width: 10),
                  Text(
                    'Breed',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: _breedFilter != 'All' ? FontWeight.w700 : FontWeight.w500,
                      color: appColor(0xFF2C2C2E),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  if (_breedFilter != 'All')
                    Text(
                      _breedFilter,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: appColor(0xFF8B5CF6),
                      ),
                    ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 18, color: appColor(0xFF8E8E93)),
                ],
              ),
            ],
          ),
        ),
        if (_taskCategoryFilter != 'All' || _breedFilter != 'All') ...[
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: 'clear',
            child: Row(
              children: [
                Icon(Icons.clear, size: 16, color: appColor(0xFFDC2626)),
                SizedBox(width: 10),
                Text(
                  'Clear Filters',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: appColor(0xFFDC2626),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );

    if (selected == 'category') {
      if (mounted) _showCategoryFilterMenu(context, position);
    } else if (selected == 'breed') {
      if (mounted) _showBreedFilterMenu(context, position);
    } else if (selected == 'clear') {
      setState(() {
        _taskCategoryFilter = 'All';
        _breedFilter = 'All';
      });
    }
  }

  void _showCategoryFilterMenu(BuildContext context, RelativeRect position) async {
    const categories = ['All', 'Health', 'Operations', 'Breeding', 'Custom'];
    final selected = await showMenu<String>(
      context: context,
      position: position,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 4,
      items: categories.map((cat) {
        final isSelected = _taskCategoryFilter.toLowerCase() == cat.toLowerCase();
        return PopupMenuItem<String>(
          value: cat,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                cat == 'All' ? 'All Categories' : cat,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? appColor(0xFF8B5CF6) : appColor(0xFF2C2C2E),
                ),
              ),
              if (isSelected)
                Icon(Icons.check, size: 18, color: appColor(0xFF8B5CF6)),
            ],
          ),
        );
      }).toList(),
    );

    if (selected != null) {
      setState(() {
        _taskCategoryFilter = selected;
      });
    }
  }

  void _showBreedFilterMenu(BuildContext context, RelativeRect position) async {
    final breeds = _getUniqueBreeds();
    final selected = await showMenu<String>(
      context: context,
      position: position,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 4,
      items: breeds.map((breed) {
        final isSelected = _breedFilter.trim().toLowerCase() == breed.trim().toLowerCase();
        return PopupMenuItem<String>(
          value: breed,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                breed,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? appColor(0xFF8B5CF6) : appColor(0xFF2C2C2E),
                ),
              ),
              if (isSelected)
                Icon(Icons.check, size: 18, color: appColor(0xFF8B5CF6)),
            ],
          ),
        );
      }).toList(),
    );

    if (selected != null) {
      setState(() {
        _breedFilter = selected;
      });
    }
  }

  Widget _buildTabs() {
    return Container(
      color: appSurface(0xFF8F8A90),
      height: 46,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            _buildTabPill('Task'),
            const SizedBox(width: 20),
            _buildTabPill('Breeding Plan'),
            const SizedBox(width: 20),
            _buildTabPill('Wait List'),
            const SizedBox(width: 20),
            _buildTabPill('Note Pad'),
            const SizedBox(width: 20),
            _buildTabPill('Breeding Calculator'),
            const SizedBox(width: 20),
            _buildTabPill('Contacts'),
          ],
        ),
      ),
    );
  }

  Widget _buildTabPill(String label) {
    final isActive = _selectedCategory == label;
    return GestureDetector(
      onTap: () {
        if (_selectedCategory == 'Note Pad') {
          SettingsService.instance.setTaskNotes(_notePadController.text);
        }
        setState(() => _selectedCategory = label);
      },
      child: Container(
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
            label.toUpperCase(),
            style: TextStyle(
              fontSize: 13,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
              color: isActive ? Colors.white : Colors.white.withOpacity(0.65),
              letterSpacing: 0.4,
            ),
          ),
        ),
      ),
    );
  }

  void _onSwipeGreyBar(bool isLeftSwipe) {
    if (_selectedCategory == 'Note Pad') {
      SettingsService.instance.setTaskNotes(_notePadController.text);
    }
    const categories = [
      'Task',
      'Breeding Plan',
      'Wait List',
      'Note Pad',
      'Breeding Calculator',
      'Contacts',
    ];
    int currentIndex = categories.indexOf(_selectedCategory);
    if (currentIndex == -1) currentIndex = 0;

    if (isLeftSwipe) {
      if (currentIndex < categories.length - 1) {
        setState(() => _selectedCategory = categories[currentIndex + 1]);
      }
    } else {
      if (currentIndex > 0) {
        setState(() => _selectedCategory = categories[currentIndex - 1]);
      }
    }
  }

  Widget _buildFAB() {
    if (_selectedCategory == 'Breeding Plan' || _selectedCategory == 'Note Pad' || _selectedCategory == 'Breeding Calculator') {
      return const SizedBox.shrink();
    }
    return SizedBox(
      width: 46,
      height: 46,
      child: FloatingActionButton(
        heroTag: null,
        onPressed: () {
          if (_selectedCategory == 'Breeding Plan') {
            _showAddBreedingPlanDialog();
          } else if (_selectedCategory == 'Contacts') {
            _showAddContactDialog();
          } else if (_selectedCategory == 'Wait List') {
            _showAddWaitlistDialog();
          } else {
            _showNewScheduleDialog(context);
          }
        },
        backgroundColor: appSurface(0xFFE6BEFE),
        elevation: 4,
        shape: const CircleBorder(),
        child: Icon(PhosphorIcons.plus(PhosphorIconsStyle.bold), color: Colors.white, size: 20),
      ),
    );
  }

  Widget _buildSectionCard({
    required Widget header,
    required List<Widget> tasks,
    required bool isExpanded,
    required bool isEmpty,
    required String emptyText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: header,
        ),
        if (isExpanded) ...[
          const SizedBox(height: 6),
          if (isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              child: Text(
                emptyText,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: appColor(0xFF636366),
                ),
              ),
            )
          else
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: kAppCardWhite,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: appSurface(0xFFE5E5EA)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: tasks,
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildSectionHeader({
    required String title,
    required int count,
    required bool isExpanded,
    required VoidCallback onToggle,
  }) {
    Color headerBg = appSurface(0xFFF2F2F7);
    Color headerBorder = appSurface(0xFFE5E5EA);
    if (title.toUpperCase().contains('TODAY')) {
      headerBg = appSurface(0xFFFFBCE7); // Pink color from Home page
      headerBorder = appSurface(0xFFFFBCE7);
    } else if (title.toUpperCase().contains('UPCOMING')) {
      headerBg = appSurface(0xFFCDEEFE); // Soft pastel blue
      headerBorder = appSurface(0xFFBAE5FD);
    } else if (title.toUpperCase().contains('ARCHIVE')) {
      headerBg = appSurface(0xFFD4F7D4); // Soft pastel green
      headerBorder = appSurface(0xFFC0EFC0);
    }

    return GestureDetector(
      onTap: onToggle,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: headerBg,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: headerBorder, width: 0.8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: appColor(0xFF4F4F56),
                letterSpacing: 0.6,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: appColor(0xFF4F4F56),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  isExpanded ? PhosphorIcons.caretUp() : PhosphorIcons.caretDown(),
                  size: 15,
                  color: appColor(0xFF787880),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title, [int? count, Widget? trailing]) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: appSurface(0xFFFFBCE7), // Pink from Home page (kHeaderPink)
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: appColor(0xFF4F4F56),
                letterSpacing: 0.6,
              ),
            ),
            if (trailing != null)
              trailing
            else if (count != null)
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: appColor(0xFF4F4F56),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTaskList() {
    switch (_selectedCategory) {
      case 'Breeding Plan':
        return _buildBreedingPlanView();
      case 'Wait List':
        return _buildWaitlistView();
      case 'Note Pad':
        return _buildNotePadView();
      case 'Breeding Calculator':
        return _buildBreedingCalculatorView();
      case 'Contacts':
        return _buildContactsView();
      case 'Task':
      default:
        return _buildTaskView();
    }
  }

  Widget _buildTaskView() {
    final todayTasks = _getFilteredTodayTasks();
    final upcomingTasks = _getFilteredUpcomingTasks();
    final archivedTasks = _getFilteredArchivedTasks();

    return Container(
      color: kTaskPageBg,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 12),
        children: [
          // DUE SECTION
          _buildSectionCard(
            header: _buildSectionHeader(
              title: 'TODAY & OVERDUE',
              count: _getFilteredTodayTasksCount(),
              isExpanded: _showToday,
              onToggle: () => setState(() => _showToday = !_showToday),
            ),
            tasks: todayTasks,
            isExpanded: _showToday,
            isEmpty: todayTasks.isEmpty && !_isLoading,
            emptyText: _isFilterActive() ? 'No tasks match your filter' : 'No Task due',
          ),

          const SizedBox(height: 16),

          // UPCOMING SECTION
          _buildSectionCard(
            header: _buildSectionHeader(
              title: 'UPCOMING',
              count: _getFilteredUpcomingTasksCount(),
              isExpanded: _showUpcoming,
              onToggle: () => setState(() => _showUpcoming = !_showUpcoming),
            ),
            tasks: upcomingTasks,
            isExpanded: _showUpcoming,
            isEmpty: upcomingTasks.isEmpty && !_isLoading,
            emptyText: _isFilterActive() ? 'No upcoming tasks match your filter' : 'No upcoming tasks',
          ),

          // ARCHIVE SECTION (Vanish if empty)
          if (archivedTasks.isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildSectionCard(
              header: _buildSectionHeader(
                title: 'ARCHIVE',
                count: _getFilteredArchivedTasksCount(),
                isExpanded: _showArchive,
                onToggle: () => setState(() => _showArchive = !_showArchive),
              ),
              tasks: archivedTasks,
              isExpanded: _showArchive,
              isEmpty: archivedTasks.isEmpty && !_isLoading,
              emptyText: _isFilterActive() ? 'No archived tasks match your filter' : 'No archived tasks',
            ),
          ],

          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _buildNotePadView() {
    return Container(
      color: kTaskPageBg,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        children: [
          Text(
            'NOTE PAD',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: appColor(0xFF6B5B95),
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            constraints: const BoxConstraints(minHeight: 280),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: appSurface(0xFFE5E5EA)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _notePadController,
              minLines: 8,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (text) {
                SettingsService.instance.setTaskNotes(text);
              },
              style: TextStyle(
                fontSize: 14.5,
                color: appColor(0xFF2C2C2E),
                height: 1.5,
              ),
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                hintText: 'Type your notes here...',
                hintStyle: TextStyle(color: appColor(0xFFC7C7CC), fontSize: 14.5),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Auto Saved',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: appColor(0xFF787774),
              ),
            ),
          ),
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  DateTime _subtractMonths(DateTime date, int months) {
    int year = date.year;
    int month = date.month - months;
    while (month <= 0) {
      month += 12;
      year -= 1;
    }
    final daysInTargetMonth = DateTime(year, month + 1, 0).day;
    final day = date.day > daysInTargetMonth ? daysInTargetMonth : date.day;
    return DateTime(year, month, day);
  }

  String _formatCalDate(DateTime date) {
    return DateFormat('MM-dd-yyyy').format(date);
  }

  Widget _buildBreedingCalculatorView() {
    // 6 Class calculations
    final senior6Breed = _formatCalDate(_subtractMonths(_breedingShowDate, 9));
    final intermediate6Start = _formatCalDate(_subtractMonths(_breedingShowDate, 9));
    final intermediate6End = _formatCalDate(_subtractMonths(_breedingShowDate, 7).subtract(const Duration(days: 1)));
    final juniorStart = _formatCalDate(_subtractMonths(_breedingShowDate, 7));
    final juniorEnd = _formatCalDate(_subtractMonths(_breedingShowDate, 5));
    final meatPenBreed = _formatCalDate(_breedingShowDate.subtract(const Duration(days: 101)));

    // 4 Class calculations
    final senior4Breed = _formatCalDate(_subtractMonths(_breedingShowDate, 7));

    Widget buildCalItem(String label, String value) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: appColor(0xFF3A3A3C),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: kAppCardWhite,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: appSurface(0xFFE5E5EA), width: 1.2),
              ),
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: appColor(0xFF787774),
                ),
              ),
            ),
          ],
        ),
      );
    }

    Widget buildClassCard(String title, List<Widget> items) {
      return Container(
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: appSurface(0xFFE5E5EA), width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              color: appSurface(0xFFEADBEE),
              child: Center(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: appColor(0xFF2C2C2E),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: items,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      color: kAppCardWhite,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        children: [
          // Header Bar matching Breeding Calculator.jpg: Home Page Pink
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: appSurface(0xFFFFBCE7), // Home Page Pink
              borderRadius: BorderRadius.circular(10),
            ),
            child: Center(
              child: Text(
                'Breeding Date Calculator',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: appColor(0xFF2C2C2E),
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),

          // Date Selector Field (Show Date) matching Breeding Calculator.jpg
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Enter show date',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: appColor(0xFF2C2C2E),
                ),
              ),
              GestureDetector(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _breedingShowDate,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2040),
                    builder: (context, child) {
                      if (isAppDark) return child!;
        return Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: ColorScheme.light(
                            primary: appSurface(0xFFEADBEE),
                            onPrimary: appColor(0xFF2C2C2E),
                            onSurface: appColor(0xFF2C2C2E),
                          ),
                        ),
                        child: child!,
                      );
                    },
                  );
                  if (picked != null) {
                    setState(() => _breedingShowDate = picked);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: kAppCardWhite,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: appSurface(0xFFD1D1D6), width: 1.2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        DateFormat('MM-dd-yyyy').format(_breedingShowDate),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: appColor(0xFF2C2C2E),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.calendar_today_rounded, size: 16, color: appColor(0xFF787774)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // 6 Class Card
          buildClassCard(
            '6 Class',
            [
              buildCalItem('Seniors', 'Before : $senior6Breed'),
              buildCalItem('Intermediates', 'Between : $intermediate6Start & $intermediate6End'),
              buildCalItem('Juniors 4 – 5 mon', 'Between : $juniorStart & $juniorEnd'),
              buildCalItem('Meat Pens under 10 wks', 'Starting : $meatPenBreed'),
            ],
          ),
          const SizedBox(height: 20),

          // 4 Class Card
          buildClassCard(
            '4 Class',
            [
              buildCalItem('Seniors', 'Before : $senior4Breed'),
              buildCalItem('Juniors 4 – 5 mon', 'Between : $juniorStart & $juniorEnd'),
              buildCalItem('Meat Pens under 10 wks', 'Starting : $meatPenBreed'),
            ],
          ),
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _buildWaitlistView() {
    return Container(
      color: kTaskPageBg,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        children: [
          Text(
            'WAIT LIST',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: appColor(0xFF6B5B95),
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 10),
          _buildWaitlistSection(),
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  List<Widget> _getFilteredTodayTasks() {
    List<Map<String, dynamic>> filtered = [];
    for (var task in _todayTasks) {
      if (task['completedAt'] != null && SettingsService.instance.autoRemoveCompletedTasks) continue;
      if (task['completedAt'] != null) continue;
      if (!_shouldShowCategory(task['category'] ?? 'Operations')) continue;
      if (!_shouldShowBreed(task['breed']?.toString())) continue;
      if (!_matchesSearch(task['name'] ?? task['task'] ?? 'Task', null, _getTaskLocation(task))) continue;
      filtered.add(task);
    }
    return _buildGroupedTaskWidgets(filtered, isToday: true);
  }

  List<Widget> _getFilteredUpcomingTasks() {
    List<Map<String, dynamic>> filtered = [];
    for (var task in _upcomingTasks) {
      if (task['completedAt'] != null && SettingsService.instance.autoRemoveCompletedTasks) continue;
      if (task['completedAt'] != null) continue;
      if (!_shouldShowCategory(task['category'] ?? 'Operations')) continue;
      if (!_shouldShowBreed(task['breed']?.toString())) continue;
      if (!_matchesSearch(task['name'] ?? task['task'] ?? 'Task', null, _getTaskLocation(task))) continue;
      filtered.add(task);
    }
    return _buildGroupedTaskWidgets(filtered, isToday: false);
  }

  int _getFilteredArchivedTasksCount() {
    int count = 0;
    final seen = <String>{};
    for (var task in [
      ..._todayTasks,
      ..._upcomingTasks
    ]) {
      if (task['completedAt'] == null) continue;
      final idKey = '${task['isPipelineTask'] == true ? 'p' : 's'}_${task['id']}';
      if (seen.contains(idKey)) continue;
      seen.add(idKey);
      if (!_shouldShowCategory(task['category'] ?? 'Operations')) continue;
      if (!_shouldShowBreed(task['breed']?.toString())) continue;
      if (!_matchesSearch(task['name'] ?? task['task'] ?? 'Task', null, _getTaskLocation(task))) continue;
      count++;
    }
    return count;
  }

  List<Widget> _getFilteredArchivedTasks() {
    final filtered = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (var task in [
      ..._todayTasks,
      ..._upcomingTasks
    ]) {
      if (task['completedAt'] == null) continue;
      final idKey = '${task['isPipelineTask'] == true ? 'p' : 's'}_${task['id']}';
      if (seen.contains(idKey)) continue;
      seen.add(idKey);
      if (!_shouldShowCategory(task['category'] ?? 'Operations')) continue;
      if (!_shouldShowBreed(task['breed']?.toString())) continue;
      if (!_matchesSearch(task['name'] ?? task['task'] ?? 'Task', null, _getTaskLocation(task))) continue;
      filtered.add(task);
    }
    return _buildGroupedTaskWidgets(filtered, isToday: false);
  }

  String _getTaskBunnyName(Map<String, dynamic> task) {
    if (task['isAllBunnies'] == 1 ||
        task['isAllBunnies'] == true ||
        task['isAllBunnies'] == '1' ||
        task['rabbitId'] == 'all' ||
        task['rabbitId'] == 'ALL') {
      return 'All Bunnies';
    }
    final rabbitId = task['rabbitId']?.toString();
    if (rabbitId != null && _rabbitNameMap.containsKey(rabbitId)) {
      return _rabbitNameMap[rabbitId]!;
    }
    final entities = task['linkedEntities'];
    if (entities is List && entities.isNotEmpty) {
      if (entities.any((e) => e is Map && (e['id'] == 'all' || e['name'] == 'All Bunnies' || e['isAll'] == 'true'))) {
        return 'All Bunnies';
      }
      final totalActive = _rabbitNameMap.length;
      if (totalActive > 1 && entities.length >= totalActive) {
        return 'All Bunnies';
      }
      final names = entities
          .map((e) {
            if (e is Map) {
              final id = e['id']?.toString();
              if (id != null && _rabbitNameMap.containsKey(id)) {
                return _rabbitNameMap[id]!;
              }
              return e['name']?.toString();
            }
            return e?.toString();
          })
          .where((n) => n != null && n.isNotEmpty && n != 'Unlinked')
          .toList();
      if (names.isNotEmpty) {
        if (totalActive > 1 && names.length >= totalActive) {
          return 'All Bunnies';
        }
        return names.join(', ');
      }
    }
    return '';
  }

  List<Widget> _buildGroupedTaskWidgets(List<Map<String, dynamic>> tasks, {required bool isToday}) {
    // Group tasks by normalized task name + due date
    final Map<String, List<Map<String, dynamic>>> groups = {};
    for (var task in tasks) {
      final name = (task['name'] ?? task['task'] ?? 'Task').toString().trim().toLowerCase();
      final dueDateStr = (task['dueDate'] ?? '').toString().split('T')[0];
      final key = '${name}___${dueDateStr.isNotEmpty ? dueDateStr : (isToday ? 'today' : 'upcoming')}';
      groups.putIfAbsent(key, () => []).add(task);
    }

    List<Widget> widgets = [];
    int rowIndex = 0;

    for (var entry in groups.entries) {
      final groupTasks = entry.value;
      final rowBgColor = rowIndex.isEven ? appSurface(0xFFF2F2F7) : kAppCardWhite;
      final firstTask = groupTasks.first;
      final name = firstTask['name'] ?? firstTask['task'] ?? 'Task';
      final taskCategory = firstTask['category'] ?? 'Operations';
      final dueDate = DateTime.tryParse(firstTask['dueDate'] ?? '');
      final isOverdue = dueDate != null && dueDate.isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day));
      final isDueToday = dueDate != null && dueDate.year == DateTime.now().year && dueDate.month == DateTime.now().month && dueDate.day == DateTime.now().day;

      String dateStr;
      if (isOverdue) {
        final diff = DateTime.now().difference(dueDate!).inDays;
        dateStr = '$diff day${diff > 1 ? 's' : ''} overdue';
      } else if (isDueToday || isToday) {
        dateStr = 'Today';
      } else if (dueDate != null) {
        dateStr = FormatUtils.formatDateShort(dueDate);
      } else {
        dateStr = isToday ? 'Today' : 'Upcoming';
      }

      if (groupTasks.length == 1) {
        final task = groupTasks.first;
        final bunnyName = _getTaskBunnyName(task);
        widgets.add(_buildSingleTask(
          title: name,
          category: taskCategory,
          categoryColor: _getCategoryColor(taskCategory),
          categoryTextColor: _getCategoryTextColor(taskCategory),
          icon: _getCategoryIcon(taskCategory),
          bunnyName: bunnyName,
          date: dateStr,
          isOverdue: isOverdue,
          taskType: task['taskType']?.toString() ?? 'scheduled',
          rabbitId: task['rabbitId']?.toString(),
          task: task,
          backgroundColor: rowBgColor,
        ));
      } else {
        widgets.add(_buildGroupedTaskCard(
          title: name,
          date: dateStr,
          isOverdue: isOverdue,
          isToday: isDueToday || isToday,
          groupTasks: groupTasks,
          backgroundColor: rowBgColor,
        ));
      }
      rowIndex++;
    }

    return widgets;
  }

  Widget _buildGroupedTaskCard({
    required String title,
    required String date,
    required bool isOverdue,
    required bool isToday,
    required List<Map<String, dynamic>> groupTasks,
    Color backgroundColor = const AppSurfaceColor(0xFFFFFFFF, 0xFF1E2028),
  }) {
    return Container(
      margin: EdgeInsets.zero,
      decoration: BoxDecoration(
        color: backgroundColor,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header: Task Name + Date (Finance Page Style: w600, #4F4F56)
            // Starts with 42px offset to align title with single tasks, and ends with 34px placeholder to align date with single tasks
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(width: 42),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: appColor(0xFF4F4F56),
                      height: 1.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  date,
                  style: TextStyle(
                    fontSize: 12,
                    color: isOverdue
                        ? appColor(0xFFEF4444)
                        : isToday
                            ? appColor(0xFF10B981)
                            : appColor(0xFF6B7280),
                    fontWeight: (isOverdue || isToday) ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
                const SizedBox(width: 4),
                const SizedBox(width: 34), // Matches 3-dots width on single tasks
              ],
            ),
            const SizedBox(height: 2),
            // Indented list of bunnies
            ...groupTasks.map((task) {
              final isCompleted = task['completedAt'] != null;
              final rawId = task['id'];
              final trackId = rawId is int ? rawId : rawId?.hashCode;
              final isIgnored = trackId != null && _ignoredTasks.contains(trackId);
              final bunnyName = _getTaskBunnyName(task);
              final displayName = bunnyName.isNotEmpty ? bunnyName : 'Unlinked';

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Generous touch hitbox for circle checkbox (matching single task 38x38)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: isIgnored
                        ? null
                        : () {
                            if (isCompleted) {
                              _handleTaskUncomplete(task);
                            } else {
                              _handleTaskComplete(task);
                            }
                          },
                    child: Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      child: Container(
                        width: 17,
                        height: 17,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isCompleted ? appSurface(0xFFD6C3F9) : Colors.transparent,
                          border: Border.all(
                            color: isCompleted ? appSurface(0xFFD6C3F9) : appSurface(0xFFB0B0B8),
                            width: 1.5,
                          ),
                        ),
                        child: isCompleted
                            ? const Center(
                                child: Icon(Icons.check, size: 11, color: Colors.white),
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  // Indented dash and Bunny name in purple
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: isIgnored
                          ? null
                          : () {
                              if (isCompleted) {
                                _handleTaskUncomplete(task);
                              } else {
                                _handleTaskComplete(task);
                              }
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          displayName,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: (isCompleted || isIgnored) ? appColor(0xFF9CA3AF) : appColor(0xFF8B5CF6),
                            decoration: (isCompleted || isIgnored) ? TextDecoration.lineThrough : null,
                            letterSpacing: 0.3,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  // 3 dots options menu
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _showTaskOptionsSheet(task),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      child: Icon(Icons.more_horiz, size: 22, color: appColor(0xFF787774)),
                    ),
                  ),
                ],
              );
            }).toList(),
          ],
        ),
      ),
    );
  }

  Widget _buildSingleTask({
    required String title,
    required String category,
    required Color categoryColor,
    required Color categoryTextColor,
    required IconData icon,
    required String bunnyName,
    required String date,
    required bool isOverdue,
    String? taskType,
    String? rabbitId,
    Map<String, dynamic>? task,
    Color backgroundColor = const AppSurfaceColor(0xFFFFFFFF, 0xFF1E2028),
  }) {
    final isCompleted = task?['completedAt'] != null;
    final rawId = task?['id'];
    final trackId = rawId is int ? rawId : rawId?.hashCode;
    final isIgnored = trackId != null && _ignoredTasks.contains(trackId);
    final isToday = date == 'Today';

    return Container(
      margin: EdgeInsets.zero,
      decoration: BoxDecoration(
        color: backgroundColor,
      ),
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Column 1: Generous touch target for circle Checkbox
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: isIgnored
                    ? null
                    : () {
                        if (task != null) {
                          if (isCompleted) {
                            _handleTaskUncomplete(task);
                          } else {
                            _handleTaskComplete(task);
                          }
                        }
                      },
                child: Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  child: Container(
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isCompleted ? appSurface(0xFFD6C3F9) : Colors.transparent,
                      border: Border.all(
                        color: isCompleted ? appSurface(0xFFD6C3F9) : appSurface(0xFFB0B0B8),
                        width: 1.5,
                      ),
                    ),
                    child: isCompleted
                        ? const Center(
                            child: Icon(Icons.check, size: 11, color: Colors.white),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              // Column 2: Content (Finance style font: fontSize 14, w600, Color 0xFF4F4F56)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: isIgnored
                      ? null
                      : () {
                          if (task != null) {
                            if (isCompleted) {
                              _handleTaskUncomplete(task);
                            } else if (taskType != null && taskType != 'scheduled' && taskType != 'general') {
                              _handleTaskTap(taskType, rabbitId, title);
                            } else {
                              _handleTaskComplete(task);
                            }
                          }
                        },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: (isCompleted || isIgnored) ? appColor(0xFF9CA3AF) : appColor(0xFF4F4F56),
                            decoration: (isCompleted || isIgnored) ? TextDecoration.lineThrough : null,
                            height: 1.2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (bunnyName.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            bunnyName,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF8B5CF6),
                              letterSpacing: 0.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Column 3: Due date status
              Text(
                date,
                style: TextStyle(
                  fontSize: 12,
                  color: isOverdue
                      ? appColor(0xFFEF4444)
                      : isToday
                          ? appColor(0xFF10B981)
                          : appColor(0xFF6B7280),
                  fontWeight: (isOverdue || isToday) ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
              const SizedBox(width: 4),
              // Column 4: Options Menu (3 dots)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _showTaskOptionsSheet(task),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: Icon(Icons.more_horiz, size: 22, color: appColor(0xFF787774)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTag(String label, Color bgColor, Color textColor, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: textColor),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }

  void _showTaskOptionsSheet(Map<String, dynamic>? task) {
    if (task == null) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: kAppCardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            InkWell(
              onTap: () {
                Navigator.pop(context);
                final isPipeline = task['isPipelineTask'] == true;
                if (!isPipeline) {
                  _showEditTaskDialog(task);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('System tasks cannot be edited directly.'), backgroundColor: kPrimary),
                  );
                }
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                child: Text(
                  'Edit',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: appColor(0xFF1F2937),
                  ),
                ),
              ),
            ),
            Divider(height: 1, color: appSurface(0xFFF3F4F6)),
            InkWell(
              onTap: () async {
                Navigator.pop(context);
                final isPipeline = task['isPipelineTask'] == true;
                if (isPipeline) {
                  await _db.deleteTask(task['id'].toString());
                } else {
                  final taskId = task['id'] as int?;
                  if (taskId != null) await _db.deleteScheduledTask(taskId);
                }
                await _loadScheduledTasks();
                await _loadStats();
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                child: Text(
                  'Delete',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: appColor(0xFFEF4444),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupTaskFromMultiple({required String title, required String category, required String date, required bool isOverdue, required List<Map<String, dynamic>> tasks, Color backgroundColor = const AppSurfaceColor(0xFFFFFFFF, 0xFF1E2028)}) {
    final categoryColor = _getCategoryColor(category);
    final categoryTextColor = _getCategoryTextColor(category);
    final icon = _getCategoryIcon(category);
    final groupId = '$title-group';
    final isExpanded = _expandedGroups.contains(groupId);
    final allIgnored = tasks.every((t) {
      final id = t['id'];
      final trackId = id is int ? id : id?.hashCode;
      return trackId != null && _ignoredTasks.contains(trackId);
    });
    final subTasks = tasks.map((t) {
      final entities = t['linkedEntities'];
      String name = 'Unknown';
      String loc = '';
      if (entities is List && entities.isNotEmpty) {
        final first = entities.first;
        if (first is Map) {
          name = first['name']?.toString() ?? 'Unknown';
          loc = first['cage']?.toString() ?? first['barn']?.toString() ?? '';
        }
      }
      return {
        'dbId': t['id'],
        'name': name,
        'location': loc.isNotEmpty ? loc : _getTaskLocation(t),
        'task': t
      };
    }).toList();
    return _buildGroupContainer(
        title: title,
        count: tasks.length,
        category: category,
        categoryColor: categoryColor,
        categoryTextColor: categoryTextColor,
        icon: icon,
        date: date,
        isOverdue: isOverdue,
        groupId: groupId,
        isExpanded: isExpanded,
        allIgnored: allIgnored,
        subTasks: subTasks,
        backgroundColor: backgroundColor,
        onGroupIgnore: () => setState(() {
              if (allIgnored) {
                for (var t in tasks) {
                  final id = t['id'];
                  final tid = id is int ? id : id?.hashCode;
                  if (tid != null) _ignoredTasks.remove(tid);
                }
              } else {
                for (var t in tasks) {
                  final id = t['id'];
                  final tid = id is int ? id : id?.hashCode;
                  if (tid != null) _ignoredTasks.add(tid);
                }
              }
            }),
        onGroupComplete: () async {
          final allCompleted = tasks.every((t) => t['completedAt'] != null);
          if (allCompleted) {
            for (var t in tasks) await _handleTaskUncomplete(t, reload: false);
          } else {
            for (var t in tasks) {
              if (t['completedAt'] == null) await _handleTaskComplete(t, reload: false);
            }
          }
          await _loadScheduledTasks();
          await _loadStats();
        });
  }

  Widget _buildGroupTaskFromEntities({required Map<String, dynamic> task, required bool isToday, Color backgroundColor = const AppSurfaceColor(0xFFFFFFFF, 0xFF1E2028)}) {
    final title = task['name'] ?? task['task'] ?? 'Task';
    final category = task['category'] ?? 'Operations';
    final rawId = task['id'];
    final trackId = rawId is int ? rawId : rawId?.hashCode;
    final dueDate = DateTime.tryParse(task['dueDate'] ?? '');
    final dateStr = isToday ? 'Today' : (dueDate != null ? _formatDueDate(dueDate) : 'Upcoming');
    final isOverdue = isToday ? _isTaskOverdue(task['dueDate']) : false;
    final entities = task['linkedEntities'] as List? ?? [];
    final groupId = '$title-entity-group';
    final isExpanded = _expandedGroups.contains(groupId);
    final isIgnored = trackId != null && _ignoredTasks.contains(trackId);
    final subTasks = entities.map((e) {
      final em = e is Map ? e : {};
      return {
        'dbId': rawId,
        'name': em['name']?.toString() ?? 'Unknown',
        'location': em['cage']?.toString() ?? em['barn']?.toString() ?? '',
        'task': task
      };
    }).toList();
    return _buildGroupContainer(
        title: title,
        count: entities.length,
        category: category,
        categoryColor: _getCategoryColor(category),
        categoryTextColor: _getCategoryTextColor(category),
        icon: _getCategoryIcon(category),
        date: dateStr,
        isOverdue: isOverdue,
        groupId: groupId,
        isExpanded: isExpanded,
        allIgnored: isIgnored,
        subTasks: subTasks,
        backgroundColor: backgroundColor,
        onGroupIgnore: rawId != null ? () => _handleTaskIgnore(rawId) : null,
        onGroupComplete: () async {
          if (task['completedAt'] != null)
            await _handleTaskUncomplete(task);
          else
            await _handleTaskComplete(task);
        });
  }

  Widget _buildGroupContainer({
    required String title,
    required int count,
    required String category,
    required Color categoryColor,
    required Color categoryTextColor,
    required IconData icon,
    required String date,
    required bool isOverdue,
    required String groupId,
    required bool isExpanded,
    required bool allIgnored,
    required List<Map<String, dynamic>> subTasks,
    Color backgroundColor = const AppSurfaceColor(0xFFFFFFFF, 0xFF1E2028),
    VoidCallback? onGroupIgnore,
    VoidCallback? onGroupComplete,
  }) {
    final isGroupCompleted = subTasks.every((sub) => (sub['task'] as Map<String, dynamic>?)?['completedAt'] != null);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: kNeutral200),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() {
              if (isExpanded)
                _expandedGroups.remove(groupId);
              else
                _expandedGroups.add(groupId);
            }),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: allIgnored ? null : onGroupComplete,
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: isGroupCompleted ? kLilacDeep : Colors.transparent,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isGroupCompleted ? kLilacDeep : kNeutral400,
                          width: 2,
                        ),
                      ),
                      child: isGroupCompleted
                          ? const Center(
                              child: Icon(Icons.check, size: 16, color: Colors.white),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Text(
                                '$title ($count)',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: (isGroupCompleted || allIgnored) ? kNeutral500 : kNeutral900,
                                  decoration: (isGroupCompleted || allIgnored) ? TextDecoration.lineThrough : null,
                                  height: 1.35,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              date,
                              style: TextStyle(
                                fontSize: 12,
                                color: isOverdue ? kError : kNeutral600,
                              ),
                            ),
                            SizedBox(
                              width: 36,
                              child: Icon(
                                isExpanded ? PhosphorIcons.caretUp() : PhosphorIcons.caretDown(),
                                size: 18,
                                color: kNeutral400,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        _buildTag(category, categoryColor, categoryTextColor, icon: icon),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Container(
              decoration: BoxDecoration(
                color: kNeutral50,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(6)),
              ),
              child: Column(
                children: subTasks.map((sub) {
                  final subName = sub['name'] as String? ?? 'Unknown';
                  final subLoc = sub['location'] as String? ?? '';
                  final subRawId = sub['dbId'];
                  final subTask = sub['task'] as Map<String, dynamic>?;
                  final isSubCompleted = subTask?['completedAt'] != null;

                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: kNeutral200)),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: 40),
                        GestureDetector(
                          onTap: () {
                            if (subTask == null) return;
                            if (isSubCompleted)
                              _handleTaskUncomplete(subTask);
                            else
                              _handleTaskComplete(subTask);
                          },
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              color: isSubCompleted ? kLilacDeep : Colors.transparent,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSubCompleted ? kLilacDeep : kNeutral400,
                                width: 2,
                              ),
                            ),
                            child: isSubCompleted ? const Icon(Icons.check, size: 12, color: Colors.white) : null,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                subName,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: isSubCompleted ? kNeutral500 : kNeutral900,
                                  decoration: isSubCompleted ? TextDecoration.lineThrough : null,
                                ),
                              ),
                              if (subLoc.isNotEmpty)
                                Text(
                                  subLoc,
                                  style: TextStyle(fontSize: 12, color: kNeutral500),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 60),
      child: Column(
        children: [
          Icon(
            _isFilterActive() ? PhosphorIcons.funnelX() : PhosphorIcons.checkCircle(),
            size: 48,
            color: kLilacLight,
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(
              fontSize: 14,
              color: kNeutral500,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
          ),
          if (_isFilterActive()) ...[
            const SizedBox(height: 14),
            TextButton(
              onPressed: () => setState(() {
                _breedFilter = 'All';
                _searchQuery = '';
                _selectedCategory = 'Task';
              }),
              child: Text(
                'Clear Filters',
                style: TextStyle(
                  color: kLilacDeep,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBreedingPlanView() {
    final filteredPlans = _breedingPlans.where((plan) {
      final doe = _rabbitMap[plan['doeId']];
      if (doe != null && !_shouldShowBreed(doe.breed)) return false;
      if (_searchQuery.isNotEmpty) {
        final doeName = doe != null ? doe.name : (_rabbitNameMap[plan['doeId']] ?? '');
        final buck = _rabbitMap[plan['buckId']];
        final buckName = buck != null ? buck.name : (_rabbitNameMap[plan['buckId']] ?? '');
        final query = _searchQuery.toLowerCase();
        return doeName.toLowerCase().contains(query) || buckName.toLowerCase().contains(query);
      }
      return true;
    }).toList();

    // Group available does by breed (case-insensitive canonical key to prevent duplicates)
    final Map<String, String> canonicalBreedNames = {};
    final Map<String, List<Rabbit>> doesByBreed = {};
    for (final doe in _allDoes) {
      if (!_shouldShowBreed(doe.breed)) continue;
      if (_searchQuery.isNotEmpty) {
        final query = _searchQuery.toLowerCase();
        final match = doe.name.toLowerCase().contains(query) ||
            (doe.breederPrefix?.toLowerCase().contains(query) ?? false) ||
            (doe.earNumber?.toLowerCase().contains(query) ?? false) ||
            doe.breed.toLowerCase().contains(query);
        if (!match) continue;
      }
      final trimmedBreed = doe.breed.trim();
      final displayBreed = trimmedBreed.isNotEmpty ? trimmedBreed : 'Other';
      final normKey = displayBreed.toLowerCase();
      canonicalBreedNames.putIfAbsent(normKey, () => displayBreed);
      doesByBreed.putIfAbsent(normKey, () => []).add(doe);
    }

    final sortedKeys = doesByBreed.keys.toList()
      ..sort((a, b) => canonicalBreedNames[a]!.toLowerCase().compareTo(canonicalBreedNames[b]!.toLowerCase()));

    for (final k in sortedKeys) {
      doesByBreed[k]!.sort((a, b) {
        final dateA = _doeAvailableDateMap[a.id] ?? DateTime.now();
        final dateB = _doeAvailableDateMap[b.id] ?? DateTime.now();
        final comp = dateA.compareTo(dateB);
        if (comp != 0) return comp;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    }

    return Container(
      color: kTaskPageBg,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        children: [
          // 1. BREEDING PLAN SECTION
          _buildSectionTitle(
            'BREEDING PLAN',
            null,
            GestureDetector(
              onTap: () => _showAddBreedingPlanDialog(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                decoration: BoxDecoration(
                  color: appSurface(0xFFF3E8FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: appSurface(0xFFE2BFFB)),
                ),
                child: Text(
                  'Add',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: appColor(0xFF8B5CF6),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          if (filteredPlans.isEmpty)
            _buildEmptyState('No planned matings scheduled.')
          else
            ...filteredPlans.map((plan) => _buildBreedingPlanCard(plan)),

          const SizedBox(height: 18),

          // 2. AVAILABLE DATES SECTION
          _buildSectionTitle('AVAILABLE DATES'),
          const SizedBox(height: 6),
          if (sortedKeys.isEmpty)
            _buildEmptyState('No does available.')
          else
            ...sortedKeys.map((key) => _buildBreedAvailableDoesSection(canonicalBreedNames[key]!, doesByBreed[key]!)).toList(),

          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _buildBreedAvailableDoesSection(String breed, List<Rabbit> does) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          margin: const EdgeInsets.only(top: 6, bottom: 6),
          decoration: BoxDecoration(
            color: appSurface(0xFFBAE6FD), // Sky blue banner matching AvailableDoes.jpg
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            breed,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: appColor(0xFF0C4A6E),
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: kAppCardWhite,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: kNeutral200),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: does.asMap().entries.map((entry) {
              final idx = entry.key;
              final doe = entry.value;
              final isLast = idx == does.length - 1;
              return _buildAvailableDoeRow(doe, isLast: isLast);
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildAvailableDoeRow(Rabbit doe, {required bool isLast}) {
    final availDate = _doeAvailableDateMap[doe.id] ?? DateTime.now();
    final isAlreadyPlanned = _breedingPlans.any((p) => p['doeId'] == doe.id);

    final prefix = (doe.breederPrefix ?? '').trim();
    final ear = (doe.earNumber ?? '').trim();
    final name = doe.name.trim();

    String titleText;
    if (prefix.isNotEmpty && prefix.toLowerCase() != name.toLowerCase()) {
      titleText = '$prefix - $name';
    } else if (ear.isNotEmpty && ear.toLowerCase() != name.toLowerCase()) {
      titleText = '$ear - $name';
    } else {
      titleText = name;
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isTodayOrPast = !availDate.isAfter(today);
    final formattedDate = isTodayOrPast ? 'Today' : DateFormat('MMM dd, yyyy').format(availDate);

    return InkWell(
      onTap: () {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => FutureBreedingPlanModal(
            initialDoe: doe,
            initialPlannedDate: isTodayOrPast ? today : availDate,
            onSaved: () {
              _loadBreedingPlans();
            },
          ),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          border: isLast ? null : Border(bottom: BorderSide(color: appSurface(0xFFF2F2F7), width: 1)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titleText,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: appColor(0xFF2C2C2E),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Ready $formattedDate',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: appColor(0xFF787774),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (isAlreadyPlanned)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Add Task',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: appColor(0xFFC7C7CC),
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Rebreed task\nadded',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: appColor(0xFF787774),
                      height: 1.15,
                    ),
                  ),
                ],
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: appSurface(0xFFF3E8FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: appSurface(0xFFE2BFFB)),
                ),
                child: Text(
                  'Add',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: appColor(0xFF8B5CF6),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildContactsView() {
    return Container(
      color: kTaskPageBg,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        children: [
          Text(
            'CONTACTS',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: appColor(0xFF6B5B95),
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            constraints: const BoxConstraints(minHeight: 380),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: appSurface(0xFFE5E5EA)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: _contacts.isEmpty
                ? Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'No contacts added yet.\nTap + to add one.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: appColor(0xFF71717A),
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                    ),
                  )
                : Column(
                    children: _contacts.asMap().entries.map((e) {
                      final idx = e.key;
                      final contact = e.value;
                      final isLast = idx == _contacts.length - 1;
                      return _buildContactCard(contact, isLast: isLast);
                    }).toList(),
                  ),
          ),
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _buildContactCard(Map<String, dynamic> contact, {bool isLast = false}) {
    final name = (contact['name']?.toString() ?? '').trim();
    final farmName = (contact['farmName']?.toString() ?? '').trim();
    final phone = (contact['phone']?.toString() ?? '').trim();

    final displayName = farmName.isNotEmpty ? farmName : (name.isNotEmpty ? name : 'Contact');
    final subtitleName = (farmName.isNotEmpty && name.isNotEmpty && name != farmName) ? name : null;
    final initialLetter = displayName.isNotEmpty ? displayName.substring(0, 1).toUpperCase() : '?';

    return Container(
      margin: EdgeInsets.only(bottom: isLast ? 0 : 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: appSurface(0xFFE5E5EA), width: 1),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: appSurface(0xFFF2F0F7),
            child: Text(
              initialLetter,
              style: TextStyle(
                color: appColor(0xFF4A3477),
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                    color: appColor(0xFF18181B),
                  ),
                ),
                if (subtitleName != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitleName,
                    style: TextStyle(fontSize: 12, color: appColor(0xFF71717A)),
                  ),
                ],
                if (phone.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(PhosphorIcons.phone(), size: 12, color: appColor(0xFF71717A)),
                      const SizedBox(width: 4),
                      Text(
                        FormatUtils.formatPhoneNumber(phone),
                        style: TextStyle(
                          fontSize: 12,
                          color: appColor(0xFF71717A),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          _buildContactMenu(contact),
        ],
      ),
    );
  }

  Widget _buildContactMenu(Map<String, dynamic> contact) {
    return PopupMenuButton<String>(
      icon: Icon(PhosphorIcons.dotsThreeVertical(), color: appColor(0xFFC4C4C8), size: 18),
      onSelected: (val) {
        if (val == 'edit') _showAddContactDialog(existing: contact);
        if (val == 'delete') _deleteContact(contact['id']);
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'edit', child: Text('Edit')),
        PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: kError))),
      ],
    );
  }

  Future<void> _deleteContact(String id) async {
    final confirm = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Delete Contact?',
      content: 'Are you sure you want to remove this contact?',
      cancelText: 'Cancel',
      confirmText: 'Delete',
      isDestructive: true,
    );
    if (confirm == true) {
      await _db.deleteContact(id);
      _loadContacts();
    }
  }

  // ==================== WAITLIST SECTION ====================

  Widget _buildWaitlistSection() {
    final Map<String, String> canonicalBreedNames = {};
    final Map<String, List<Map<String, dynamic>>> waitlistByBreed = {};

    for (final item in _waitlist) {
      final breedStr = (item['breed']?.toString() ?? '').trim();
      var breeds = breedStr.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      if (breeds.isEmpty) breeds = ['General / Any Breed'];
      for (var displayBreed in breeds) {
        final lower = displayBreed.toLowerCase();
        if (lower == 'netherlands' || lower == 'netherland dwarfs' || lower == 'netherland dwarf') {
          displayBreed = 'Netherland Dwarf';
        }
        final normKey = displayBreed.toLowerCase();
        canonicalBreedNames.putIfAbsent(normKey, () => displayBreed);
        waitlistByBreed.putIfAbsent(normKey, () => []).add(item);
      }
    }

    final sortedKeys = waitlistByBreed.keys.toList()
      ..sort((a, b) => canonicalBreedNames[a]!.toLowerCase().compareTo(canonicalBreedNames[b]!.toLowerCase()));

    if (_waitlist.isEmpty) {
      return Container(
        constraints: const BoxConstraints(minHeight: 380),
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: appSurface(0xFFE5E5EA)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Text(
              'No waitlist entries yet.\nTap + to add one.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: appColor(0xFF71717A),
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: sortedKeys.map((key) => _buildBreedWaitlistCard(canonicalBreedNames[key]!, waitlistByBreed[key]!)).toList(),
    );
  }

  Widget _buildBreedWaitlistCard(String breed, List<Map<String, dynamic>> entries) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      constraints: const BoxConstraints(minHeight: 380),
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: appSurface(0xFFE5E5EA)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: appSurface(0xFFFFBCE7), // Pink bar from Home page (kHeaderPink)
            child: Center(
              child: Text(
                breed,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: appColor(0xFF4F4F56),
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
          ...entries.asMap().entries.map((e) {
            final idx = e.key;
            final item = e.value;
            final isLast = idx == entries.length - 1;
            return _buildWaitlistRow(item, index: idx, isLast: isLast);
          }),
        ],
      ),
    );
  }

  Widget _buildWaitlistRow(Map<String, dynamic> item, {required int index, required bool isLast}) {
    final createdAt = DateTime.tryParse(item['createdAt']?.toString() ?? '') ?? DateTime.now();
    final dateStr = DateFormat('MMM dd').format(createdAt);
    final name = (item['name']?.toString() ?? '').trim();
    final deposit = (item['deposit']?.toString() ?? '').trim();
    final colorPref = (item['colorPreferred']?.toString() ?? '').trim();
    final gender = item['gender']?.toString();
    final isOdd = index % 2 == 1;
    final rowBg = isOdd ? appSurface(0xFFF9F9FB) : kAppCardWhite;

    return Material(
      color: rowBg,
      child: InkWell(
        onTap: () => _showWaitlistDetailsDialog(item),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            border: isLast ? null : Border(bottom: BorderSide(color: appSurface(0xFFF2F2F7), width: 1)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 52,
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    dateStr,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: appColor(0xFF71717A),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: appColor(0xFF71717A),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (deposit.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        () {
                          final clean = deposit.replaceFirst(RegExp(r'^deposit:?\s*', caseSensitive: false), '').trim();
                          final amount = clean.startsWith(FormatUtils.currencySymbol) || clean.startsWith('\$')
                              ? clean
                              : '${FormatUtils.currencySymbol}$clean';
                          return 'Deposit: $amount';
                        }(),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: appColor(0xFF059669),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: SizedBox(
                  width: 20,
                  child: Center(
                    child: _buildWaitlistGenderWidget(gender),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    colorPref.isNotEmpty ? colorPref : 'Any Color',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: appColor(0xFF71717A),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: () => _confirmDeleteWaitlist(item),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.delete,
                    size: 19,
                    color: appColor(0xFFDC2626),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWaitlistGenderWidget(String? gender) {
    final g = (gender ?? '').toLowerCase();
    if (g.contains('buck') || g.contains('male') || g.contains('♂')) {
      return Icon(
        PhosphorIcons.genderMale(PhosphorIconsStyle.bold),
        size: 16,
        color: appColor(0xFF2563EB), // Blue for buck
      );
    } else if (g.contains('doe') || g.contains('female') || g.contains('♀')) {
      return Icon(
        PhosphorIcons.genderFemale(PhosphorIconsStyle.bold),
        size: 16,
        color: appColor(0xFFEC4899), // Pink for doe
      );
    }
    // Any is chosen -> Purple icon
    return Icon(
      PhosphorIcons.genderIntersex(PhosphorIconsStyle.bold),
      size: 16,
      color: appColor(0xFF9333EA), // Purple for Any
    );
  }

  Future<void> _showWaitlistDetailsDialog(Map<String, dynamic> entry) async {
    final createdAt = DateTime.tryParse(entry['createdAt']?.toString() ?? '') ?? DateTime.now();
    final dateStr = DateFormat('MMM dd, yyyy').format(createdAt);
    final name = (entry['name']?.toString() ?? '').trim();
    final phone = (entry['phone']?.toString() ?? '').trim();
    final email = (entry['email']?.toString() ?? '').trim();
    final userName = (entry['userName']?.toString() ?? '').trim();
    final breed = (entry['breed']?.toString() ?? '').trim();
    final gender = (entry['gender']?.toString() ?? '').trim();
    final colorPref = (entry['colorPreferred']?.toString() ?? '').trim();
    final deposit = (entry['deposit']?.toString() ?? '').trim();
    final notes = (entry['specialNotes']?.toString() ?? '').trim();

    await showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Container(
          color: kAppCardWhite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header matching homepage pink with filled delete button (with lines inside) and close button
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                color: appSurface(0xFFFFBCE7), // Pink like in the homepage
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Waitlist Details',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: appColor(0xFF4F4F56),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(Icons.delete, color: appColor(0xFFDC2626), size: 24),
                          tooltip: 'Delete',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () async {
                            Navigator.pop(ctx);
                            await _confirmDeleteWaitlist(entry);
                          },
                        ),
                        const SizedBox(width: 14),
                        IconButton(
                          icon: Icon(Icons.close, color: appColor(0xFF4F4F56), size: 22),
                          tooltip: 'Close',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [

              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildWaitlistDetailRow('Name', name.isNotEmpty ? name : '—', isBold: true),
                      if (userName.isNotEmpty) _buildWaitlistDetailRow('User Name', userName),
                      if (phone.isNotEmpty) _buildWaitlistDetailRow('Phone', FormatUtils.formatPhoneNumber(phone)),
                      if (email.isNotEmpty) _buildWaitlistDetailRow('Email', email),
                      _buildWaitlistDetailRow('Breed Preferred', breed.isNotEmpty ? breed : 'General / Any'),
                      _buildWaitlistDetailRow('Gender', gender.isNotEmpty ? gender : 'Any'),
                      _buildWaitlistDetailRow('Color Preferred', colorPref.isNotEmpty ? colorPref : 'Any'),
                      if (deposit.isNotEmpty)
                        _buildWaitlistDetailRow(
                          'Deposit Paid',
                          () {
                            final clean = deposit.replaceFirst(RegExp(r'^deposit:?\s*', caseSensitive: false), '').trim();
                            return clean.startsWith(FormatUtils.currencySymbol) || clean.startsWith('\$')
                                ? clean
                                : '${FormatUtils.currencySymbol}$clean';
                          }(),
                        ),
                      _buildWaitlistDetailRow('Date Added', dateStr),
                      if (notes.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          'Special Notes',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: appColor(0xFF71717A),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: appSurface(0xFFF9FAFB),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: appSurface(0xFFE5E7EB)),
                          ),
                          child: Text(
                            notes,
                            style: TextStyle(
                              fontSize: 13,
                              color: appColor(0xFF374151),
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _showAddWaitlistDialog(existing: entry);
                    },
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: appColor(0xFF4A3477),
                      side: BorderSide(color: appSurface(0xFFD8B4FE)),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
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

  Widget _buildWaitlistDetailRow(String label, String value, {bool isBold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: appColor(0xFF71717A),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
                color: appColor(0xFF18181B),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddWaitlistDialog({Map<String, dynamic>? existing}) async {
    final nameController = TextEditingController(text: existing?['name'] ?? '');
    final phoneController = TextEditingController(text: FormatUtils.formatPhoneNumber(existing?['phone'] ?? ''));
    final emailController = TextEditingController(text: existing?['email'] ?? '');
    final userNameController = TextEditingController(text: existing?['userName'] ?? '');
    final colorController = TextEditingController(text: existing?['colorPreferred'] ?? '');
    final depositController = TextEditingController(text: existing?['deposit']?.toString() ?? '');
    final notesController = TextEditingController(text: existing?['specialNotes'] ?? '');
    String selectedGender = existing?['gender'] ?? 'Any';
    bool isSaving = false;

    // Available breeds collection from herd
    final Map<String, String> normalizedBreeds = {};
    void addBreed(String? raw) {
      if (raw == null) return;
      String trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      final lower = trimmed.toLowerCase();
      if (lower == 'netherlands' || lower == 'netherland dwarfs' || lower == 'netherland dwarf') {
        trimmed = 'Netherland Dwarf';
      }
      final key = trimmed.toLowerCase();
      if (!normalizedBreeds.containsKey(key)) {
        normalizedBreeds[key] = trimmed;
      }
    }

    addBreed('General');
    for (final r in _rabbitMap.values) {
      addBreed(r.breed);
    }
    for (final d in _allDoes) {
      addBreed(d.breed);
    }
    for (final b in _availableBreeds) {
      addBreed(b);
    }
    for (final b in SettingsService.instance.breeds) {
      addBreed(b['name']);
    }
    if (existing?['breed'] != null && existing!['breed'].toString().trim().isNotEmpty) {
      for (final part in existing['breed'].toString().split(',')) {
        addBreed(part);
      }
    }

    final breedList = normalizedBreeds.values.toList()
      ..sort((a, b) {
        if (a == 'General') return -1;
        if (b == 'General') return 1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });

    final rawBreedStr = existing?['breed']?.toString() ?? '';
    List<String> selectedBreeds = rawBreedStr
        .split(',')
        .map((b) => b.trim())
        .where((b) => b.isNotEmpty)
        .toList();
    if (selectedBreeds.isEmpty) {
      selectedBreeds = [breedList.contains('Netherland Dwarf') ? 'Netherland Dwarf' : breedList.first];
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final sortedBreeds = normalizedBreeds.values.toList()
            ..sort((a, b) {
              if (a == 'General') return -1;
              if (b == 'General') return 1;
              return a.toLowerCase().compareTo(b.toLowerCase());
            });

          return Container(
            decoration: BoxDecoration(
              color: kAppCardWhite,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.9,
            ),
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom,
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildModalHeader(context, existing != null ? 'Edit Waitlist' : 'Add to Waitlist'),

                  // Spacious form matching WL3.jpg and Contacts / Tasks field styles
                  Flexible(
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Name (full width)
                          _buildWaitlistField('Name', nameController, capitalizeWords: true),
                          const SizedBox(height: 14),

                          // Phone (full width)
                          _buildWaitlistField(
                            'Phone',
                            phoneController,
                            keyboardType: TextInputType.phone,
                            inputFormatters: [PhoneNumberFormatter()],
                          ),
                          const SizedBox(height: 14),

                          // Row: Email & User Name
                          Row(
                            children: [
                              Expanded(
                                child: _buildWaitlistField(
                                  'Email',
                                  emailController,
                                  keyboardType: TextInputType.emailAddress,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(child: _buildWaitlistField('User Name', userNameController, capitalizeWords: true)),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // Breed Preferred (full width, multi-select supported per WL3.jpg)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Breed Preferred',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF4A3E6D),
                                ),
                              ),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
                                  final picked = await _showMultiBreedPicker(context, selectedBreeds, sortedBreeds);
                                  if (picked != null && picked.isNotEmpty) {
                                    setModalState(() {
                                      selectedBreeds = picked;
                                    });
                                  }
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: kAppCardWhite,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: appSurface(0xFFD6CEE2)),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          selectedBreeds.isEmpty ? 'Select breed(s)' : selectedBreeds.join(', '),
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: selectedBreeds.isEmpty ? appColor(0xFF9CA3AF) : appColor(0xFF4F4F56),
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      Icon(Icons.arrow_drop_down, color: appColor(0xFF4A3E6D), size: 24),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // Gender Radio Row matching WL3.jpg
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Gender',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF4A3E6D),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: ['Any', 'Buck', 'Doe'].map((g) {
                                  final isSel = selectedGender.toLowerCase() == g.toLowerCase();
                                  return GestureDetector(
                                    onTap: () => setModalState(() => selectedGender = g),
                                    behavior: HitTestBehavior.opaque,
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 28, top: 4, bottom: 4),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            isSel ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                                            size: 20,
                                            color: isSel ? appColor(0xFF7B6BA0) : appColor(0xFF9E9E9E),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            g,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                              color: isSel ? appColor(0xFF4A3E6D) : appColor(0xFF4F4F56),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // Row: Color Preferred & Deposit Paid
                          Row(
                            children: [
                              Expanded(child: _buildWaitlistField('Color Preferred', colorController, capitalizeFirst: true)),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _buildWaitlistField(
                                  'Deposit Paid',
                                  depositController,
                                  keyboardType: TextInputType.text,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // Special Notes (full width)
                          _buildWaitlistField('Special Notes', notesController, maxLines: 2, capitalizeFirst: true),
                          const SizedBox(height: 22),

                          // Full-width Add to Waitlist button matching WL3.jpg
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: ElevatedButton(
                              onPressed: isSaving ? null : () async {
                                final name = nameController.text.trim();
                                if (name.isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Please enter a name'), backgroundColor: appSurface(0xFFDC2626)),
                                  );
                                  return;
                                }
                                setModalState(() => isSaving = true);
                                try {
                                  final entry = {
                                    'id': existing?['id'] ?? 'wl_${DateTime.now().millisecondsSinceEpoch}',
                                    'name': name,
                                    'phone': phoneController.text.trim(),
                                    'email': emailController.text.trim(),
                                    'userName': userNameController.text.trim(),
                                    'breed': selectedBreeds.isEmpty ? 'General' : selectedBreeds.join(', '),
                                    'gender': selectedGender,
                                    'colorPreferred': colorController.text.trim(),
                                    'deposit': depositController.text.trim(),
                                    'specialNotes': notesController.text.trim(),
                                    'createdAt': existing?['createdAt'] ?? DateTime.now().toIso8601String(),
                                  };
                                  if (existing != null) {
                                    await _db.updateWaitlistEntry(entry);
                                  } else {
                                    await _db.insertWaitlistEntry(entry);
                                  }
                                  await _loadWaitlist();
                                  if (ctx.mounted) {
                                    Navigator.pop(ctx);
                                  }
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(existing != null ? 'Waitlist entry updated' : 'Added to waitlist'),
                                        backgroundColor: appSurface(0xFF2C2C2E),
                                        behavior: SnackBarBehavior.floating,
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Error saving: $e'), backgroundColor: appSurface(0xFFDC2626)),
                                    );
                                  }
                                } finally {
                                  if (ctx.mounted) setModalState(() => isSaving = false);
                                }
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: appSurface(0xFFE6BEFE), // Soft lilac matching WL3.jpg
                                foregroundColor: appColor(0xFF4A3E6D),
                                disabledBackgroundColor: appSurface(0xFFE6BEFE).withValues(alpha: 0.6),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                elevation: 0,
                              ),
                              child: isSaving
                                  ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: appColor(0xFF4A3E6D)))
                                  : Text(
                                      existing != null ? 'Update Waitlist' : 'Add to Waitlist',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: appColor(0xFF4A3E6D),
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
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

  Future<List<String>?> _showMultiBreedPicker(
    BuildContext context,
    List<String> initialSelected,
    List<String> allBreeds,
  ) async {
    final selected = Set<String>.from(initialSelected);
    final availableBreeds = List<String>.from(allBreeds);

    return showDialog<List<String>>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setPickerState) {
          return AlertDialog(
            backgroundColor: kAppCardWhite,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            contentPadding: EdgeInsets.zero,
            titlePadding: EdgeInsets.zero,
            title: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: appSurface(0xFFECDDFB),
                borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Select Breeds',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: appColor(0xFF2C2C2E)),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.pop(dialogCtx),
                    child: Icon(Icons.close, size: 20, color: appColor(0xFF4A3477)),
                  ),
                ],
              ),
            ),
            content: SizedBox(
              width: double.maxFinite,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.55,
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ...availableBreeds.map((breed) {
                      final isChecked = selected.contains(breed);
                      return CheckboxListTile(
                        value: isChecked,
                        dense: true,
                        activeColor: appColor(0xFF7B6BA0),
                        title: Text(
                          breed,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: isChecked ? FontWeight.w700 : FontWeight.w500,
                            color: appColor(0xFF2C2C2E),
                          ),
                        ),
                        controlAffinity: ListTileControlAffinity.leading,
                        onChanged: (val) {
                          setPickerState(() {
                            if (val == true) {
                              selected.add(breed);
                            } else {
                              selected.remove(breed);
                            }
                          });
                        },
                      );
                    }),
                    ListTile(
                      dense: true,
                      leading: Icon(Icons.add, color: appColor(0xFF7B6BA0)),
                      title: Text(
                        'Add Custom Breed...',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: appColor(0xFF7B6BA0),
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                      onTap: () async {
                        final custom = await _showCustomBreedPrompt(context);
                        if (custom != null && custom.trim().isNotEmpty) {
                          final trimmed = custom.trim();
                          setPickerState(() {
                            if (!availableBreeds.contains(trimmed)) {
                              availableBreeds.add(trimmed);
                            }
                            selected.add(trimmed);
                          });
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            actionsPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: Text('Cancel', style: TextStyle(color: appColor(0xFF71717A), fontWeight: FontWeight.w600)),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogCtx, selected.toList()),
                style: ElevatedButton.styleFrom(
                  backgroundColor: appSurface(0xFF7B6BA0),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
                child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<String?> _showCustomBreedPrompt(BuildContext context) async {
    final customController = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: kAppCardWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        contentPadding: EdgeInsets.zero,
        titlePadding: EdgeInsets.zero,
        title: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: appSurface(0xFFECDDFB), // Matching Consistency.jpg prompt header
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Custom Breed',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: appColor(0xFF2C2C2E)),
              ),
              GestureDetector(
                onTap: () => Navigator.pop(dialogCtx),
                child: Icon(Icons.close, size: 20, color: appColor(0xFF4A3477)),
              ),
            ],
          ),
        ),
        content: Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: customController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: appColor(0xFF4F4F56)),
            decoration: InputDecoration(
              hintText: 'Enter breed name',
              hintStyle: TextStyle(fontSize: 13, color: appColor(0xFF9CA3AF), fontWeight: FontWeight.w400),
              filled: true,
              fillColor: kAppCardWhite,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5),
              ),
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text('Cancel', style: TextStyle(color: appColor(0xFF71717A), fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogCtx, customController.text),
            style: ElevatedButton.styleFrom(
              backgroundColor: appSurface(0xFF7B6BA0),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
            child: const Text('OK', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _buildWaitlistField(
    String label,
    TextEditingController controller, {
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
    String? hintText,
    int maxLines = 1,
    bool capitalizeWords = false,
    bool capitalizeFirst = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4A3E6D),
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          textCapitalization: capitalizeWords
              ? TextCapitalization.words
              : (capitalizeFirst ? TextCapitalization.sentences : TextCapitalization.none),
          inputFormatters: capitalizeWords
              ? [...?inputFormatters, _CapitalizeWordsFormatter()]
              : (capitalizeFirst ? [...?inputFormatters, CapitalizeFirstFormatter()] : inputFormatters),
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: appColor(0xFF4F4F56)),
          decoration: InputDecoration(
            hintText: hintText,
            hintStyle: TextStyle(fontSize: 13, color: appColor(0xFF9CA3AF), fontWeight: FontWeight.w400),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            filled: true,
            fillColor: kAppCardWhite,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGenderChip(
    String label,
    String value,
    IconData? icon,
    Color? iconColor,
    String currentSelected,
    ValueChanged<String> onSelected,
  ) {
    final isSelected = currentSelected.toLowerCase() == value.toLowerCase();
    return Expanded(
      child: GestureDetector(
        onTap: () => onSelected(value),
        behavior: HitTestBehavior.opaque,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? appSurface(0xFFECDDFB) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 12, color: iconColor),
                const SizedBox(width: 2),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected ? appColor(0xFF4A3477) : appColor(0xFF787880),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteWaitlist(Map<String, dynamic> item) async {
    final name = item['name'] ?? 'this entry';
    final confirmed = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Delete Waitlist Entry?',
      content: 'Are you sure you want to remove $name from the waitlist?',
      cancelText: 'Cancel',
      confirmText: 'Delete',
      isDestructive: true,
    );

    if (confirmed == true) {
      await _db.deleteWaitlistEntry(item['id']);
      await _loadWaitlist();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$name removed from waitlist'),
            backgroundColor: appSurface(0xFF2C2C2E),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    }
  }

  void _showContactsAddMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: kAppCardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFF3E8FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(PhosphorIcons.userPlus(), color: kLilacDeep),
                ),
                title: const Text('Add Breeder Contact', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Add a rabbit breeder to contacts'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showAddContactDialog();
                },
              ),
              const Divider(),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: appSurface(0xFFFCE7F3),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(PhosphorIcons.clipboardText(), color: appColor(0xFF9D3B66)),
                ),
                title: const Text('Add Waitlist Entry', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Add a customer to the waitlist'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showAddWaitlistDialog();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBreedingPlanCard(Map<String, dynamic> plan) {
    final doe = _rabbitMap[plan['doeId']];
    final buck = _rabbitMap[plan['buckId']];
    final doeName = doe != null ? doe.name : (_rabbitNameMap[plan['doeId']] ?? 'Unknown Doe');
    final buckName = buck != null ? buck.name : (_rabbitNameMap[plan['buckId']] ?? 'Unknown Buck');
    final date = DateTime.tryParse(plan['plannedDate'] ?? '');
    final today = DateTime.now();
    final isFuture = date != null && date.isAfter(DateTime(today.year, today.month, today.day));

    TextSpan _buildRabbitNameSpan(Rabbit? rabbit, Color nameColor, String fallback) {
      if (rabbit == null) {
        return TextSpan(text: fallback, style: TextStyle(color: nameColor, fontWeight: FontWeight.w700));
      }
      final prefix = (rabbit.breederPrefix ?? '').trim();
      final name = rabbit.name.trim();
      return TextSpan(
        children: [
          if (prefix.isNotEmpty)
            TextSpan(
              text: '$prefix ',
              style: TextStyle(color: appColor(0xFF555555), fontWeight: FontWeight.w700),
            ),
          TextSpan(
            text: name,
            style: TextStyle(color: nameColor, fontWeight: FontWeight.w700),
          ),
        ],
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kNeutral200),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                if (isFuture) {
                  // Planned date has NOT arrived yet — prompt with bright purple dialog
                  final confirm = await showBrightPurpleDialog<bool>(
                    context: context,
                    title: 'Breeding not due',
                    content:
                        'Breeding is not due until ${DateFormat('MMM dd, yyyy').format(date!)}.\n\nDo you still want to breed today?',
                    cancelText: 'Cancel',
                    confirmText: 'OK',
                  );
                  if (confirm != true) return;
                } else {
                  // Planned date has arrived — show normal confirmation
                  final confirm = await showBrightPurpleDialog<bool>(
                    context: context,
                    title: 'Log Planned Mating?',
                    content:
                        'The planned mating date (${DateFormat('MMM dd, yyyy').format(date!)}) has occurred. Would you like to log it now?',
                    cancelText: 'Cancel',
                    confirmText: 'Log Breeding',
                  );
                  if (confirm != true) return;
                }

                final doe = await _db.getRabbit(plan['doeId']);
                final buck = await _db.getRabbit(plan['buckId']);
                if (doe == null) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Error: Doe not found'), backgroundColor: appSurface(0xFFD44C47)),
                    );
                  }
                  return;
                }
                if (mounted) {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => LogBreedingModal(
                      doe: doe,
                      buck: buck,
                      initialBreedDate: date,
                      deleteBreedingPlanId: plan['id'],
                      onComplete: () {
                        _loadBreedingPlans();
                        HomeDashboardScreen.switchToTab(0);
                      },
                    ),
                  );
                }
              },
              child: Row(
                children: [
                  const CuteGlossyHeart(size: 26),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          _buildRabbitNameSpan(doe, appColor(0xFFE04F9F), doeName),
                          style: const TextStyle(fontSize: 15),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text.rich(
                          _buildRabbitNameSpan(buck, appColor(0xFF2196F3), buckName),
                          style: const TextStyle(fontSize: 15),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(PhosphorIcons.calendar(), size: 14, color: kNeutral400),
                            const SizedBox(width: 4),
                            Text(
                              date != null ? DateFormat('MMM dd, yyyy').format(date) : 'No Date',
                              style: TextStyle(fontSize: 13, color: kNeutral600),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            icon: Icon(PhosphorIcons.pencilSimple(), color: kLilacDeep, size: 20),
            onPressed: () => _showEditBreedingPlanDialog(plan),
          ),
          IconButton(
            icon: Icon(PhosphorIcons.trash(), color: kNeutral400, size: 20),
            onPressed: () => _deleteBreedingPlan(plan['id']),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteBreedingPlan(String id) async {
    final confirm = await showBrightPurpleDialog<bool>(
      context: context,
      title: 'Delete Breeding Plan?',
      content: 'Are you sure you want to remove this planned mating?',
      cancelText: 'Cancel',
      confirmText: 'Delete',
      isDestructive: true,
    );
    if (confirm == true) {
      await _db.deleteBreedingPlan(id);
      _loadBreedingPlans();
    }
  }

  void _showSearchModal() {
    final searchController = TextEditingController(text: _searchQuery);
    showDialog(
      context: context,
      builder: (context) => BrightPurpleDialog(
        headerColor: appSurface(0xFFE2BFFB),
        borderColor: appSurface(0xFFE2BFFB),
        title: 'Search Tasks',
        contentWidget: TextField(
          controller: searchController,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'Search by task name, breed, location...',
            hintStyle: TextStyle(color: appColor(0xFFC7C7CC), fontSize: 14),
            prefixIcon: Icon(PhosphorIcons.magnifyingGlass(), color: appColor(0xFF787774), size: 18),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: kLilacLight),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: kLilacLight),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: appSurface(0xFF8B5CF6), width: 1.5),
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
          onSubmitted: (value) {
            setState(() => _searchQuery = value.trim());
            Navigator.pop(context);
          },
        ),
        actions: [
          OutlinedButton(
            onPressed: () {
              searchController.clear();
              setState(() => _searchQuery = '');
              Navigator.pop(context);
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: appColor(0xFF787774),
              side: BorderSide(color: appSurface(0xFFE2E8F0)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Clear', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: () {
              setState(() => _searchQuery = searchController.text.trim());
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: appSurface(0xFFE6BEFE),
              foregroundColor: appColor(0xFF4A3E6D),
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: Text(
              'Search',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: appColor(0xFF4A3E6D),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<String> _getUniqueBreeds() {
    final Map<String, String> canonicalMap = {};
    for (final b in _availableBreeds) {
      final trimmed = b.trim();
      if (trimmed.isEmpty) continue;
      final lower = trimmed.toLowerCase();
      if (!canonicalMap.containsKey(lower)) {
        canonicalMap[lower] = trimmed;
      }
    }
    final breeds = canonicalMap.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return [
      'All',
      ...breeds,
    ];
  }

  PopupMenuItem<String> _buildPopupItem(
    String label,
    String value,
    bool isSelected,
  ) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                color: appColor(0xFF3B3B43),
                fontSize: 14,
              ),
            ),
          ),
          if (isSelected) ...[
            Icon(Icons.check, size: 16, color: kLilacDeep),
          ],
        ],
      ),
    );
  }

  void _showNewScheduleDialog(BuildContext context, {String? initialCategory}) async {
    String selectedCategory = (initialCategory != null &&
            (initialCategory == 'Health' || initialCategory == 'Breeding' || initialCategory == 'Operations' || initialCategory == 'Custom'))
        ? initialCategory
        : 'Health';
    String? selectedTask;
    String selectedFrequency = 'Select date';
    bool isEnteringCustomName = false;
    DateTime? selectedCustomDate = DateTime.now();
    List<Rabbit> selectedRabbitsForLink = [];
    final customTaskController = TextEditingController();
    final _db2 = DatabaseService();
    bool isSaving = false;

    List<Rabbit> allRabbitsList = [];
    List<Map<String, dynamic>> directoryItems = [];
    try {
      final fetchedRabbits = await _db2.getAllRabbits();
      allRabbitsList = fetchedRabbits.where((r) => r.status != RabbitStatus.archived).toList();
      allRabbitsList.sort((a, b) {
        final breedCompare = a.breed.trim().toLowerCase().compareTo(b.breed.trim().toLowerCase());
        if (breedCompare != 0) return breedCompare;
        final nameCompare = a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase());
        if (nameCompare != 0) return nameCompare;
        final prefixCompare = (a.breederPrefix ?? '').trim().toLowerCase().compareTo((b.breederPrefix ?? '').trim().toLowerCase());
        if (prefixCompare != 0) return prefixCompare;
        final earA = (a.earNumber ?? a.id).trim().toLowerCase();
        final earB = (b.earNumber ?? b.id).trim().toLowerCase();
        return earA.compareTo(earB);
      });
      directoryItems = await _db2.getAllTaskDirectoryItems();
    } catch (e) {}

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            Widget buildCategoryRadio(String label, String value) {
              final bool isSelected = selectedCategory.toLowerCase() == value.toLowerCase();
              return GestureDetector(
                onTap: () {
                  setSheetState(() {
                    selectedCategory = value;
                    if (value == 'Custom') {
                      isEnteringCustomName = true;
                      selectedTask = null;
                    } else {
                      isEnteringCustomName = false;
                      selectedTask = null;
                      if (selectedCategory == 'Breeding') {
                        selectedRabbitsForLink = selectedRabbitsForLink.where((r) => r.type == RabbitType.doe).take(1).toList();
                      }
                    }
                  });
                },
                behavior: HitTestBehavior.opaque,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? appSurface(0xFF8B5CF6) : appSurface(0xFF94A3B8),
                          width: isSelected ? 5.5 : 1.5,
                        ),
                        color: kAppCardWhite,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: isSelected ? appColor(0xFF4A3E6D) : appColor(0xFF475569),
                      ),
                    ),
                  ],
                ),
              );
            }

            List<String> defaultTasks;
            List<String> customDirTasks = [];
            final catLower = selectedCategory.toLowerCase();

            if (catLower == 'health') {
              defaultTasks = [
                'Nail Trim',
                'Deworm',
                'Coccidiosis Med',
                'Teeth Check',
                'Weight Check',
              ];
              customDirTasks = directoryItems
                  .where((t) => (t['category'] as String?)?.toLowerCase() == 'health')
                  .map((t) => t['name'] as String)
                  .toList();
            } else if (catLower == 'breeding' || catLower == 'pregnancy') {
              defaultTasks = [
                'Palpation',
                'Add Nest Box',
                'Check for Kindle',
              ];
              customDirTasks = directoryItems
                  .where((t) => (t['category'] as String?)?.toLowerCase() == 'breeding')
                  .map((t) => t['name'] as String)
                  .toList();
            } else if (catLower == 'operations') {
              defaultTasks = [
                'Clean Trays',
                'Top Off Feed',
                'Check Water',
                'Deep Clean',
                'Cage Maintenance',
              ];
              customDirTasks = directoryItems
                  .where((t) {
                    final c = (t['category'] as String?)?.toLowerCase();
                    return c == 'operations' || c == 'husbandry' || c == 'maintenance';
                  })
                  .map((t) => t['name'] as String)
                  .toList();
            } else {
              defaultTasks = [
                'Clean Trays',
                'Nail Trim',
                'Health Check',
              ];
              customDirTasks = directoryItems
                  .where((t) => (t['category'] as String?)?.toLowerCase() == 'custom')
                  .map((t) => t['name'] as String)
                  .toList();
            }

            final List<String> currentTaskOptions = [
              if (customDirTasks.isNotEmpty)
                ...customDirTasks.where((t) => t.trim().isNotEmpty)
              else
                ...defaultTasks,
              '+ Custom',
            ];

            final isBreeding = selectedCategory == 'Breeding' || selectedCategory == 'Pregnancy';
            final availableRabbits = isBreeding
                ? allRabbitsList.where((r) => r.type == RabbitType.doe).toList()
                : allRabbitsList;

            Future<void> pickRabbit() async {
              if (isBreeding) {
                final picked = await showRabbitPickerBottomSheet(
                  context: context,
                  title: 'Select Doe',
                  rabbits: availableRabbits,
                  selectedRabbit: selectedRabbitsForLink.isNotEmpty ? selectedRabbitsForLink.first : null,
                );
                if (picked != null) {
                  setSheetState(() => selectedRabbitsForLink = [picked]);
                }
              } else {
                final picked = await showMultiRabbitPickerBottomSheet(
                  context: context,
                  title: 'Select Bunnies',
                  rabbits: availableRabbits,
                  selectedRabbits: selectedRabbitsForLink,
                );
                if (picked != null) {
                  setSheetState(() => selectedRabbitsForLink = picked);
                }
              }
            }

            return Container(
              height: MediaQuery.of(context).size.height * 0.88,
              decoration: BoxDecoration(
                color: kAppCardWhite,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Column(
                children: [
                  _buildModalHeader(context, 'New Task'),
                  Expanded(
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Category',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: appColor(0xFF4F4F56),
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(child: buildCategoryRadio('Health', 'Health')),
                              Expanded(child: buildCategoryRadio('Operations', 'Operations')),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(child: buildCategoryRadio('Breeding', 'Breeding')),
                              Expanded(child: buildCategoryRadio('Custom', 'Custom')),
                            ],
                          ),
                          const SizedBox(height: 18),
                          if (!isEnteringCustomName) ...[
                            InputDecorator(
                              decoration: InputDecoration(
                                labelText: 'Task',
                                labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                                floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                                floatingLabelBehavior: FloatingLabelBehavior.always,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
                                filled: true,
                                fillColor: kAppCardWhite,
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: (selectedTask == '+ Custom' || !currentTaskOptions.contains(selectedTask)) ? null : selectedTask,
                                  hint: Text('Select a task', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w400, color: kNeutral400)),
                                  isExpanded: true,
                                  icon: Icon(Icons.keyboard_arrow_down, color: appColor(0xFF4A3E6D)),
                                  selectedItemBuilder: (BuildContext context) {
                                    return currentTaskOptions.map((e) => Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        e,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          fontStyle: e == '+ Custom' ? FontStyle.italic : FontStyle.normal,
                                          color: e == '+ Custom' ? appColor(0xFF8B5CF6) : appColor(0xFF3A3A3C),
                                        ),
                                      ),
                                    )).toList();
                                  },
                                  items: currentTaskOptions.asMap().entries.map((entry) {
                                    final idx = entry.key;
                                    final e = entry.value;
                                    final isAlt = idx % 2 == 1;
                                    return DropdownMenuItem(
                                      value: e,
                                      child: Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: isAlt ? appSurface(0xFFF6F0FD) : kAppCardWhite,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          e,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            fontStyle: e == '+ Custom' ? FontStyle.italic : FontStyle.normal,
                                            color: e == '+ Custom' ? appColor(0xFF8B5CF6) : appColor(0xFF3A3A3C),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    if (val == '+ Custom') {
                                      setSheetState(() {
                                        isEnteringCustomName = true;
                                        selectedTask = null;
                                      });
                                    } else {
                                      setSheetState(() {
                                        selectedTask = val;
                                      });
                                    }
                                  },
                                ),
                              ),
                            ),
                          ] else ...[
                            if (selectedCategory != 'Custom') ...[
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  GestureDetector(
                                    onTap: () {
                                      setSheetState(() {
                                        isEnteringCustomName = false;
                                        customTaskController.clear();
                                      });
                                    },
                                    child: Padding(
                                      padding: EdgeInsets.only(bottom: 6),
                                      child: Text(
                                        'Choose from list',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: appColor(0xFF8B5CF6),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            _buildModalOutlinedField(
                              label: 'Task',
                              controller: customTaskController,
                              hintText: 'Enter task name',
                            ),
                          ],
                          const SizedBox(height: 16),
                          _buildModalRabbitSelectorField(
                            label: isBreeding ? 'Link to Doe' : (selectedCategory == 'Health' ? 'Link to Bunny' : 'Link to Bunny (Optional)'),
                            hint: isBreeding ? 'Select Doe' : 'Select Bunny',
                            selectedRabbits: selectedRabbitsForLink,
                            totalCount: availableRabbits.length,
                            onTap: pickRabbit,
                            onClear: isBreeding ? null : () => setSheetState(() => selectedRabbitsForLink = []),
                            prefixIcon: isBreeding ? Icons.female_rounded : Icons.pets_rounded,
                            prefixColor: isBreeding ? appColor(0xFFE04F9F) : appColor(0xFF7B6BA0),
                          ),
                          const SizedBox(height: 16),
                          InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'Frequency',
                              labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                              floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                              floatingLabelBehavior: FloatingLabelBehavior.always,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
                              filled: true,
                              fillColor: kAppCardWhite,
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: selectedFrequency,
                                isExpanded: true,
                                icon: Icon(Icons.keyboard_arrow_down, color: appColor(0xFF4A3E6D)),
                                selectedItemBuilder: (BuildContext context) {
                                  return [
                                    'Select date',
                                    'Daily',
                                    'Weekly',
                                    'Bi-Weekly',
                                    'Monthly',
                                    '2 Months starting',
                                    '3 Months starting',
                                    '4 Months starting',
                                    '6 Months starting',
                                    'Annually',
                                  ].map((e) => Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      e,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: e == 'Select date' ? FontWeight.w400 : FontWeight.w600,
                                        color: e == 'Select date' ? kNeutral400 : appColor(0xFF3A3A3C),
                                      ),
                                    ),
                                  )).toList();
                                },
                                items: [
                                  'Select date',
                                  'Daily',
                                  'Weekly',
                                  'Bi-Weekly',
                                  'Monthly',
                                  '2 Months starting',
                                  '3 Months starting',
                                  '4 Months starting',
                                  '6 Months starting',
                                  'Annually',
                                ].asMap().entries.map((entry) {
                                  final idx = entry.key;
                                  final e = entry.value;
                                  final isAlt = idx % 2 == 1;
                                  return DropdownMenuItem(
                                    value: e,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: isAlt ? appSurface(0xFFF6F0FD) : kAppCardWhite,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        e,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: e == 'Select date' ? FontWeight.w400 : FontWeight.w600,
                                          color: e == 'Select date' ? kNeutral400 : appColor(0xFF3A3A3C),
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    setSheetState(() => selectedFrequency = val);
                                  }
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (selectedFrequency != 'Daily') ...[
                            _buildModalDatePickerField(
                              context: context,
                              label: (selectedFrequency == 'Select date' || isBreeding) ? 'Due Date' : 'Starting Date',
                              value: selectedCustomDate,
                              onDateSelected: (picked) => setSheetState(() => selectedCustomDate = picked),
                            ),
                            const SizedBox(height: 16),
                          ] else ...[
                            const SizedBox(height: 8),
                          ],
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: isSaving
                            ? null
                            : () async {
                                final finalTaskName = isEnteringCustomName ? customTaskController.text.trim() : (selectedTask ?? '');
                                if (finalTaskName.isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Please select or enter a task name'), backgroundColor: appSurface(0xFFD44C47)),
                                  );
                                  return;
                                }
                                if (isBreeding && selectedRabbitsForLink.isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Please select a Doe for this breeding task'), backgroundColor: appSurface(0xFFD44C47)),
                                  );
                                  return;
                                }
                                final isDaily = selectedFrequency == 'Daily';
                                final dueDate = isDaily ? DateTime.now() : (selectedCustomDate ?? DateTime.now());
                                final freqToSave = (selectedFrequency == 'Select date') ? 'Once' : selectedFrequency;

                                final bool isAllSelected = availableRabbits.isNotEmpty && selectedRabbitsForLink.length >= availableRabbits.length;
                                List<Map<String, String>> entitiesToSave = selectedRabbitsForLink.map((r) => {
                                  'id': r.id,
                                  'name': r.name,
                                  'code': r.cage ?? r.location ?? 'No cage',
                                }).toList();
                                if (isAllSelected) {
                                  entitiesToSave.insert(0, {
                                    'id': 'all',
                                    'name': 'All Bunnies',
                                    'code': 'ALL',
                                    'isAll': 'true',
                                  });
                                }

                                setSheetState(() => isSaving = true);
                                try {
                                  await DatabaseService().insertScheduledTask({
                                    'name': finalTaskName,
                                    'category': selectedCategory,
                                    'frequency': freqToSave,
                                    'linkType': selectedRabbitsForLink.isNotEmpty ? 'rabbit' : 'unlinked',
                                    'linkedEntities': entitiesToSave,
                                    'dueDate': dueDate.toIso8601String(),
                                    'isAllBunnies': isAllSelected ? 1 : 0,
                                  });
                                  Navigator.pop(sheetContext);
                                  await _loadScheduledTasks();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Task Saved'), backgroundColor: kPrimary),
                                  );
                                } catch (e) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Error saving: $e'), backgroundColor: appSurface(0xFFD44C47)),
                                  );
                                } finally {
                                  if (mounted) setSheetState(() => isSaving = false);
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: appSurface(0xFFD4B3EE), // Consistency.jpg purple
                          disabledBackgroundColor: appSurface(0xFFEAE3F2),
                          foregroundColor: appColor(0xFF5C4A70),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: isSaving
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  valueColor: AlwaysStoppedAnimation<Color>(appColor(0xFF5C4A70)),
                                ),
                              )
                            : Text(
                                'SAVE',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: appColor(0xFF5C4A70),
                                  letterSpacing: 0.5,
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showAddContactDialog({Map<String, dynamic>? existing}) async {
    final nameController = TextEditingController(text: existing?['name'] ?? '');
    final farmController = TextEditingController(text: existing?['farmName'] ?? '');
    final phoneController = TextEditingController(text: FormatUtils.formatPhoneNumber(existing?['phone'] ?? ''));
    final emailController = TextEditingController(text: existing?['email'] ?? '');
    final notesController = TextEditingController(text: existing?['notes'] ?? '');
    bool isSaving = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          decoration: BoxDecoration(
            color: kAppCardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.9,
          ),
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildModalHeader(context, existing == null ? 'Add Contact' : 'Edit Contact'),
              Flexible(
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildModalOutlinedField(
                        label: 'Name',
                        controller: nameController,
                        capitalizeFirst: true,
                      ),
                      const SizedBox(height: 16),
                      _buildModalOutlinedField(
                        label: 'Farm Name',
                        controller: farmController,
                        capitalizeFirst: true,
                      ),
                      const SizedBox(height: 16),
                      _buildModalOutlinedField(
                        label: 'Phone',
                        controller: phoneController,
                        keyboardType: TextInputType.phone,
                        inputFormatters: [PhoneNumberFormatter()],
                      ),
                      const SizedBox(height: 16),
                      _buildModalOutlinedField(
                        label: 'Email',
                        controller: emailController,
                        keyboardType: TextInputType.emailAddress,
                      ),
                      const SizedBox(height: 16),
                      _buildModalOutlinedField(
                        label: 'Notes',
                        controller: notesController,
                        maxLines: 3,
                        capitalizeFirst: true,
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          onPressed: isSaving
                              ? null
                              : () async {
                                  final name = nameController.text.trim();
                                  final phone = phoneController.text.trim();
                                  final email = emailController.text.trim();

                                  if (name.isEmpty && phone.isEmpty && email.isEmpty) {
                                    await showBrightPurpleDialog<bool>(
                                      context: context,
                                      title: 'Required Information',
                                      content: 'Please enter Name and Phone or Email address.',
                                      confirmText: 'OK',
                                    );
                                    return;
                                  }
                                  if (name.isEmpty) {
                                    await showBrightPurpleDialog<bool>(
                                      context: context,
                                      title: 'Required Information',
                                      content: 'Please enter a contact name.',
                                      confirmText: 'OK',
                                    );
                                    return;
                                  }
                                  if (phone.isEmpty && email.isEmpty) {
                                    await showBrightPurpleDialog<bool>(
                                      context: context,
                                      title: 'Required Information',
                                      content: 'Please enter a phone number or email address.',
                                      confirmText: 'OK',
                                    );
                                    return;
                                  }
                                  setModalState(() => isSaving = true);
                                  try {
                                    final contact = {
                                      'id': existing?['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
                                      'name': name,
                                      'farmName': farmController.text.trim(),
                                      'phone': phone,
                                      'email': email,
                                      'notes': notesController.text.trim(),
                                      'createdAt': existing?['createdAt'] ?? DateTime.now().toIso8601String(),
                                    };
                                    if (existing == null) {
                                      await _db.insertContact(contact);
                                    } else {
                                      await _db.updateContact(contact);
                                    }
                                    Navigator.pop(ctx);
                                    _loadContacts();
                                  } catch (e) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Error: $e'), backgroundColor: appSurface(0xFFD44C47)),
                                    );
                                  } finally {
                                    if (mounted) setModalState(() => isSaving = false);
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: appSurface(0xFFE6BEFE),
                            foregroundColor: appColor(0xFF4A3E6D),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: isSaving
                              ? SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    valueColor: AlwaysStoppedAnimation<Color>(appColor(0xFF4A3E6D)),
                                  ),
                                )
                              : Text(
                                  existing == null ? 'Save Contact' : 'Update Contact',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: appColor(0xFF4A3E6D),
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAddBreedingPlanDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FutureBreedingPlanModal(
        onSaved: () {
          _loadBreedingPlans();
        },
      ),
    );
  }

  void _showEditBreedingPlanDialog(Map<String, dynamic> plan) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FutureBreedingPlanModal(
        existingPlan: plan,
        onSaved: () {
          _loadBreedingPlans();
        },
      ),
    );
  }

  void _showEditTaskDialog(Map<String, dynamic> task) async {
    final taskId = task['id'] as int?;
    if (taskId == null) return;

    String selectedCategory = task['category']?.toString() ?? 'Operations';
    String finalTaskName = task['name']?.toString() ?? task['task']?.toString() ?? '';
    String selectedFrequency = task['frequency']?.toString() ?? 'Weekly';
    final taskNameController = TextEditingController(text: finalTaskName);
    final _db2 = DatabaseService();
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Container(
              decoration: BoxDecoration(
                color: kAppCardWhite,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.9,
              ),
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildModalHeader(context, 'Edit Task'),
                  Flexible(
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildModalOutlinedField(
                            label: 'Task Title',
                            controller: taskNameController,
                            hintText: 'Enter task title',
                          ),
                          const SizedBox(height: 16),
                          InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'Category',
                              labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                              floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                              floatingLabelBehavior: FloatingLabelBehavior.always,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
                              filled: true,
                              fillColor: kAppCardWhite,
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: selectedCategory,
                                isExpanded: true,
                                icon: Icon(Icons.keyboard_arrow_down, color: appColor(0xFF4A3E6D)),
                                items: [
                                  'Operations',
                                  'Health',
                                  if (SettingsService.instance.meatProductionEnabled) 'Butchering',
                                  'Pregnancy',
                                  'Other'
                                ].map((e) => DropdownMenuItem(value: e, child: Text(e, style: TextStyle(fontSize: 14, color: appColor(0xFF1E293B))))).toList(),
                                onChanged: (val) {
                                  if (val != null) setSheetState(() => selectedCategory = val);
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'Frequency',
                              labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                              floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
                              floatingLabelBehavior: FloatingLabelBehavior.always,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
                              filled: true,
                              fillColor: kAppCardWhite,
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: selectedFrequency,
                                isExpanded: true,
                                icon: Icon(Icons.keyboard_arrow_down, color: appColor(0xFF4A3E6D)),
                                items: [
                                  'Daily',
                                  'Weekly',
                                  'Bi-Weekly',
                                  'Monthly',
                                  '2 Months starting',
                                  '3 Months starting',
                                  '4 Months starting',
                                  '6 Months starting',
                                  'Once'
                                ].map((e) => DropdownMenuItem(value: e, child: Text(e, style: TextStyle(fontSize: 14, color: appColor(0xFF1E293B))))).toList(),
                                onChanged: (val) {
                                  if (val != null) setSheetState(() => selectedFrequency = val);
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: ElevatedButton(
                              onPressed: isSaving
                                  ? null
                                  : () async {
                                      if (taskNameController.text.trim().isEmpty) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text('Please enter a task name'), backgroundColor: appSurface(0xFFD44C47)),
                                        );
                                        return;
                                      }
                                      setSheetState(() => isSaving = true);
                                      try {
                                        final db = await _db2.database;
                                        await db.update(
                                          'scheduled_tasks',
                                          {
                                            'name': taskNameController.text.trim(),
                                            'category': selectedCategory,
                                            'frequency': selectedFrequency
                                          },
                                          where: 'id = ?',
                                          whereArgs: [taskId],
                                        );
                                        Navigator.pop(sheetContext);
                                        await _loadScheduledTasks();
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text('Task Updated'), backgroundColor: kPrimary),
                                        );
                                      } catch (e) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text('Error updating: $e'), backgroundColor: appSurface(0xFFD44C47)),
                                        );
                                      } finally {
                                        if (mounted) setSheetState(() => isSaving = false);
                                      }
                                    },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: appSurface(0xFFE6BEFE),
                                foregroundColor: appColor(0xFF4A3E6D),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: isSaving
                                  ? SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        valueColor: AlwaysStoppedAnimation<Color>(appColor(0xFF4A3E6D)),
                                      ),
                                    )
                                  : Text(
                                      'Save Changes',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: appColor(0xFF4A3E6D),
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildModalHeader(BuildContext context, String title) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: appSurface(0xFFEADBEE), // Consistency.jpg top purple
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(bottom: BorderSide(color: appSurface(0xFFD6CEE2), width: 1)),
      ),
      child: Column(
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: appSurface(0xFF4A3E6D).withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: appColor(0xFF4A3E6D),
                  letterSpacing: -0.2,
                ),
              ),
              GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: kAppCardWhite.withValues(alpha: 0.7),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.close_rounded, color: appColor(0xFF4A3E6D), size: 20),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildModalOutlinedField({
    required String label,
    required TextEditingController controller,
    int maxLines = 1,
    TextInputType? keyboardType,
    String? hintText,
    List<TextInputFormatter>? inputFormatters,
    bool capitalizeFirst = false,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      textCapitalization: capitalizeFirst ? TextCapitalization.sentences : TextCapitalization.none,
      inputFormatters: capitalizeFirst
          ? [...?inputFormatters, CapitalizeFirstFormatter()]
          : inputFormatters,
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        hintStyle: TextStyle(color: kNeutral400, fontSize: 15, fontWeight: FontWeight.w400),
        labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
        floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
        filled: true,
        fillColor: kAppCardWhite,
      ),
      style: TextStyle(fontSize: 15, color: appColor(0xFF2C2C2E)),
    );
  }

  Widget _buildModalDatePickerField({
    required BuildContext context,
    required String label,
    required DateTime? value,
    required ValueChanged<DateTime> onDateSelected,
  }) {
    return InkWell(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: value ?? DateTime.now(),
          firstDate: DateTime.now().subtract(const Duration(days: 365 * 10)),
          lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
          builder: (context, child) {
            if (isAppDark) return child!;
        return Theme(
              data: Theme.of(context).copyWith(
                colorScheme: ColorScheme.light(
                  primary: appColor(0xFF8B5CF6),
                  onPrimary: Colors.white,
                  surface: Colors.white,
                  onSurface: appColor(0xFF2C2C2E),
                ),
                datePickerTheme: DatePickerThemeData(
                  headerBackgroundColor: appSurface(0xFFE2BFFB),
                  headerForegroundColor: appColor(0xFF463466),
                  backgroundColor: kAppCardWhite,
                  surfaceTintColor: Colors.transparent,
                  todayBorder: BorderSide(color: appSurface(0xFF8B5CF6), width: 1.5),
                  todayBackgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) return appColor(0xFF8B5CF6);
                    return null;
                  }),
                  todayForegroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) return Colors.white;
                    return appColor(0xFF8B5CF6);
                  }),
                  dayForegroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) return Colors.white;
                    if (states.contains(WidgetState.disabled)) return appColor(0xFFC7C7CC);
                    return appColor(0xFF2C2C2E);
                  }),
                  dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) return appColor(0xFF8B5CF6);
                    return null;
                  }),
                ),
              ),
              child: child!,
            );
          },
        );
        if (picked != null) {
          onDateSelected(picked);
        }
      },
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
          floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
          filled: true,
          fillColor: kAppCardWhite,
        ),
        child: Row(
          children: [
            Icon(Icons.calendar_today_rounded, color: appColor(0xFF4F4F56), size: 18),
            const SizedBox(width: 8),
            Text(
              value != null ? FormatUtils.formatDate(value) : 'Select date',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: value != null ? appColor(0xFF4F4F56) : kNeutral400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModalRabbitSelectorField({
    required String label,
    required String hint,
    required List<Rabbit> selectedRabbits,
    required VoidCallback onTap,
    VoidCallback? onClear,
    required IconData prefixIcon,
    required Color prefixColor,
    int? totalCount,
  }) {
    final bool isAllSelected = totalCount != null && totalCount > 1 && selectedRabbits.length >= totalCount;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
          floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 16),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          prefixIcon: Icon(prefixIcon, color: prefixColor, size: 20),
          suffixIcon: selectedRabbits.isNotEmpty && onClear != null
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: Icon(Icons.close, size: 18, color: appColor(0xFF787774)),
                      onPressed: onClear,
                    ),
                    Icon(Icons.arrow_drop_down, color: appColor(0xFF4F4F56)),
                    const SizedBox(width: 4),
                  ],
                )
              : Icon(Icons.arrow_drop_down, color: appColor(0xFF4F4F56)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
          filled: true,
          fillColor: kAppCardWhite,
        ),
        child: selectedRabbits.isEmpty
            ? Text(
                hint,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w400, color: kNeutral400),
              )
            : isAllSelected
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: appSurface(0xFFF3E8FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: kLilacLight),
                    ),
                    child: Text(
                      'ALL',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: appColor(0xFF4A3E6D),
                        letterSpacing: 0.5,
                      ),
                    ),
                  )
                : selectedRabbits.length == 1
                    ? _buildModalRabbitNameWidget(selectedRabbits.first, fontSize: 15)
                    : Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: selectedRabbits.map((r) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: appSurface(0xFFF3E8FF),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: kLilacLight),
                          ),
                          child: _buildModalRabbitNameWidget(r, fontSize: 13),
                        )).toList(),
                      ),
      ),
    );
  }

  Widget _buildModalRabbitNameWidget(Rabbit rabbit, {double fontSize = 15}) {
    final isDoe = rabbit.type == RabbitType.doe;
    final nameColor = isDoe ? appColor(0xFFE04F9F) : appColor(0xFF2196F3);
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
}


class CuteGlossyHeart extends StatelessWidget {
  final double size;
  const CuteGlossyHeart({super.key, this.size = 24});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: _CuteGlossyHeartPainter(),
    );
  }
}

class _CuteGlossyHeartPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Heart path scaled to fit in w, h
    final heartPath = Path();
    heartPath.moveTo(w * 0.5, h * 0.90);
    // Left curve
    heartPath.cubicTo(
      w * 0.10, h * 0.65,
      -w * 0.05, h * 0.28,
      w * 0.22, h * 0.08,
    );
    heartPath.cubicTo(
      w * 0.38, -h * 0.04,
      w * 0.50, h * 0.15,
      w * 0.50, h * 0.24,
    );
    // Right curve
    heartPath.cubicTo(
      w * 0.50, h * 0.15,
      w * 0.62, -h * 0.04,
      w * 0.78, h * 0.08,
    );
    heartPath.cubicTo(
      w * 1.05, h * 0.28,
      w * 0.90, h * 0.65,
      w * 0.50, h * 0.90,
    );
    heartPath.close();

    // Base vibrant pink fill
    final mainPaint = Paint()
      ..color = appColor(0xFFFF2E7E)
      ..style = PaintingStyle.fill;
    canvas.drawPath(heartPath, mainPaint);

    // Diagonal darker shade on bottom-right half
    canvas.save();
    canvas.clipPath(heartPath);

    final shadePath = Path();
    shadePath.moveTo(w * 0.5, h * 0.24);
    shadePath.lineTo(w * 0.25, h * 1.05);
    shadePath.lineTo(w * 1.15, h * 1.15);
    shadePath.lineTo(w * 1.15, h * 0.05);
    shadePath.close();

    final shadePaint = Paint()
      ..color = appColor(0xFFC2185B).withValues(alpha: 0.35)
      ..style = PaintingStyle.fill;
    canvas.drawPath(shadePath, shadePaint);

    // White glossy highlight dots on top-left curve (from Heart.jpg)
    // 1. Larger oval highlight
    final highlightPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    canvas.save();
    canvas.translate(w * 0.26, h * 0.27);
    canvas.rotate(-0.55);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: w * 0.14, height: h * 0.24),
      highlightPaint,
    );
    canvas.restore();

    // 2. Smaller round highlight dot below
    canvas.drawCircle(
      Offset(w * 0.19, h * 0.43),
      w * 0.06,
      highlightPaint,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Upper-cases the first letter of every word as the user types
/// ("kijiji brandon" -> "Kijiji Brandon"); the rest is left as typed.
class _CapitalizeWordsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = newValue.text;
    final b = StringBuffer();
    for (var i = 0; i < t.length; i++) {
      final startOfWord = i == 0 || t[i - 1] == ' ';
      b.write(startOfWord ? t[i].toUpperCase() : t[i]);
    }
    return newValue.copyWith(text: b.toString());
  }
}
