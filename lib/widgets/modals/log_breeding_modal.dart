import '../../utils/capitalize_first_formatter.dart';
import 'package:flutter/material.dart';
import '../../services/appearance_service.dart';
import '../../models/rabbit.dart';
import '../../services/database_service.dart';
import '../../services/settings_service.dart';
import '../../services/format_utils.dart';
import '../../constants/app_colors.dart';
import 'rabbit_picker_modal.dart';

class LogBreedingModal extends StatefulWidget {
  final Rabbit? doe;
  final Rabbit? buck;
  final DateTime? initialBreedDate;
  final String? deleteBreedingPlanId;
  final VoidCallback onComplete;
  final bool autoOpenDoePicker;
  final bool isEditing;

  const LogBreedingModal({
    Key? key,
    this.doe,
    this.buck,
    this.initialBreedDate,
    this.deleteBreedingPlanId,
    required this.onComplete,
    this.autoOpenDoePicker = false,
    this.isEditing = false,
  }) : super(key: key);

  @override
  State<LogBreedingModal> createState() => _LogBreedingModalState();
}

class _LogBreedingModalState extends State<LogBreedingModal> {
  final DatabaseService _db = DatabaseService();
  List<Rabbit> _bucks = [];
  List<Rabbit> _does = [];
  List<Rabbit> _openDoes = [];
  Rabbit? _selectedBuck;
  Rabbit? _selectedDoe;
  DateTime _breedDate = DateTime.now();
  bool _isLoading = true;
  bool _isSaving = false;
  bool _hasAutoOpenedDoePicker = false;

  // Timeline days (loaded from settings, editable by user)
  int _palpationDays = 14;
  int _nestBoxDays = 28;
  final TextEditingController _breedingNotesController = TextEditingController();
  final TextEditingController _fallOffsController = TextEditingController();
  final TextEditingController _customGestationController = TextEditingController();
  int _gestationDays = 31;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _customGestationController.dispose();
    _breedingNotesController.dispose();
    _fallOffsController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    await SettingsService.instance.init();
    final settings = SettingsService.instance;
    final bucks = await _db.getAvailableBucks();
    
    final openDoes = await _db.getOpenDoes();
    final allDoes = await _db.getAvailableDoes();

    Rabbit? preselectedBuck;
    DateTime preselectedDate = DateTime.now();
    int preselectedPalpation = settings.palpationDays;
    int preselectedNestBox = settings.nestBoxDays;
    int preselectedGestation = settings.gestationDays;
    String preselectedNotes = '';
    String preselectedFallOffs = '';

    if (widget.doe != null) {
      final doe = widget.doe!;
      preselectedPalpation = doe.customPalpationDay ?? settings.palpationDays;
      preselectedNestBox = doe.customNestBoxDay ?? settings.nestBoxDays;
      preselectedGestation = doe.customGestationDay ?? settings.gestationDays;
      preselectedDate = widget.initialBreedDate ??
          (widget.isEditing ? (doe.lastBreedDate ?? DateTime.now()) : DateTime.now());
      preselectedNotes = widget.isEditing ? (doe.breedingNotes ?? '') : '';
      preselectedFallOffs = widget.isEditing ? (doe.fallOffs?.toString() ?? '') : '';

      if (widget.buck != null) {
        preselectedBuck = bucks.firstWhere(
          (b) => b.id == widget.buck!.id,
          orElse: () {
            bucks.add(widget.buck!);
            return widget.buck!;
          },
        );
      } else if (widget.isEditing && doe.lastBreedBuckId != null) {
        preselectedBuck = bucks.firstWhere(
          (b) => b.id == doe.lastBreedBuckId,
          orElse: () => Rabbit(
            id: doe.lastBreedBuckId!,
            name: doe.lastBreedBuckId!,
            type: RabbitType.buck,
            status: RabbitStatus.active,
            breed: '',
          ),
        );
        if (!bucks.any((b) => b.id == preselectedBuck!.id)) {
          bucks.add(preselectedBuck);
        }
      }
    } else {
      if (widget.initialBreedDate != null) {
        preselectedDate = widget.initialBreedDate!;
      }
      if (widget.buck != null) {
        preselectedBuck = bucks.firstWhere(
          (b) => b.id == widget.buck!.id,
          orElse: () {
            bucks.add(widget.buck!);
            return widget.buck!;
          },
        );
      }
    }

    setState(() {
      _palpationDays = preselectedPalpation;
      _nestBoxDays = preselectedNestBox;
      _gestationDays = preselectedGestation;
      _bucks = bucks;
      _does = allDoes;
      _openDoes = openDoes;
      _selectedBuck = preselectedBuck;
      _selectedDoe = widget.doe;
      _breedDate = preselectedDate;
      _breedingNotesController.text = preselectedNotes;
      _fallOffsController.text = preselectedFallOffs;
      _isLoading = false;
    });

    if (widget.autoOpenDoePicker && widget.doe == null && !_hasAutoOpenedDoePicker && mounted) {
      _hasAutoOpenedDoePicker = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.animation != null && !route.animation!.isCompleted) {
          void listener(AnimationStatus status) {
            if (status == AnimationStatus.completed) {
              route.animation!.removeStatusListener(listener);
              if (mounted) {
                _pickDoe();
              }
            }
          }
          route.animation!.addStatusListener(listener);
        } else {
          _pickDoe();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      constraints: BoxConstraints(
        minHeight: MediaQuery.of(context).size.height * 0.88,
        maxHeight: MediaQuery.of(context).size.height * 0.95,
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: BoxDecoration(
              color: kLilacLight,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              border: Border(bottom: BorderSide(color: kLilac, width: 1)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Log Breeding',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kLilacText, letterSpacing: -0.5),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (widget.doe != null) ...[
                        const SizedBox(height: 4),
                        _buildRabbitNameWidget(widget.doe!, fontSize: 14),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: kLilacText),
                  onPressed: () => Navigator.pop(context),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Content
          Flexible(
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Doe Selection Dropdown (if widget.doe is null)
                  if (widget.doe == null) ...[
                    if (!_isLoading && _does.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: appSurface(0xFFFFF3CD),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: appSurface(0xFFFFE58F)),
                        ),
                        child: Text(
                          'No open does available. Please add or open a doe first.',
                          style: TextStyle(color: appColor(0xFF856404), fontWeight: FontWeight.w600),
                        ),
                      )
                    else
                      _buildRabbitSelectorField(
                        label: 'Select Doe',
                        selectedRabbit: _selectedDoe,
                        onTap: _isLoading ? () {} : _pickDoe,
                        prefixIcon: Icons.female_rounded,
                        prefixColor: appColor(0xFFE04F9F),
                      ),
                    const SizedBox(height: 16),
                  ],

                  // Buck Selection
                  if (_isLoading)
                    const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
                  else if (_bucks.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: appSurface(0xFFFFF3CD),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: appSurface(0xFFFFE58F)),
                      ),
                      child: Text(
                        'No bucks available. Please add a buck first.',
                        style: TextStyle(color: appColor(0xFF856404), fontWeight: FontWeight.w600),
                      ),
                    )
                  else
                    _buildRabbitSelectorField(
                      label: 'Select Buck',
                      selectedRabbit: _selectedBuck,
                      onTap: _pickBuck,
                      prefixIcon: Icons.male_rounded,
                      prefixColor: appColor(0xFF2196F3),
                    ),
                  const SizedBox(height: 16),

                  // Purple Container Card for Breed Date, Fall Offs, Breeding Notes
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    decoration: BoxDecoration(
                      color: kLilacWash,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: kLilacLight),
                    ),
                    child: Column(
                      children: [
                        _buildDatePickerField(
                          label: 'Date Bred',
                          value: _breedDate,
                          onTap: () => _selectDate(context),
                        ),
                        const SizedBox(height: 16),
                        _buildOutlinedField(
                          label: 'Fall Offs',
                          controller: _fallOffsController,
                          keyboardType: TextInputType.number,
                        ),
                        const SizedBox(height: 16),
                        _buildOutlinedField(
                          label: 'Breeding Notes',
                          controller: _breedingNotesController,
                          capitalizeFirst: true,
                          keyboardType: TextInputType.multiline,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.newline,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Timeline Preview
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    decoration: BoxDecoration(
                      color: kLilacWash.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: kLilacLight.withOpacity(0.5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Breeding Timeline',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: appColor(0xFF7B6BA0), letterSpacing: 0.5),
                        ),
                        const SizedBox(height: 12),
                        _buildTimelineItem('palpation', 'Palpation', _breedDate.add(Duration(days: _palpationDays))),
                        _buildTimelineItem('nestbox', 'Nest Box', _breedDate.add(Duration(days: _nestBoxDays))),
                        _buildTimelineItem('gestation', 'Due Date', _breedDate.add(Duration(days: _gestationDays))),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),

          // Bottom buttons
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: ((widget.doe != null || _selectedDoe != null) && _selectedBuck != null && !_isSaving) ? _saveBreeding : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: appSurface(0xFFE6BEFE),
                  foregroundColor: appColor(0xFF2C2C2E),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
                child: _isSaving
                    ? SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, color: appColor(0xFF2C2C2E)))
                    : Text(
                        'SAVE',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, letterSpacing: 0.5, color: appColor(0xFF2C2C2E)),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _selectTimelineDate(String type) async {
    DateTime initialDate;
    if (type == 'palpation') {
      initialDate = _breedDate.add(Duration(days: _palpationDays));
    } else if (type == 'nestbox') {
      initialDate = _breedDate.add(Duration(days: _nestBoxDays));
    } else {
      initialDate = _breedDate.add(Duration(days: _gestationDays));
    }

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: _breedDate,
      lastDate: _breedDate.add(const Duration(days: 90)),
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
                if (states.contains(WidgetState.selected)) {
                  return appColor(0xFF8B5CF6);
                }
                return null;
              }),
              todayForegroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return Colors.white;
                }
                return appColor(0xFF8B5CF6);
              }),
              dayForegroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return Colors.white;
                }
                if (states.contains(WidgetState.disabled)) {
                  return appColor(0xFFC7C7CC);
                }
                return appColor(0xFF2C2C2E);
              }),
              dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return appColor(0xFF8B5CF6);
                }
                return null;
              }),
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        final diff = picked.difference(_breedDate).inDays;
        if (type == 'palpation') {
          _palpationDays = diff;
        } else if (type == 'nestbox') {
          _nestBoxDays = diff;
        } else {
          _gestationDays = diff;
        }
      });
    }
  }

  Widget _buildTimelineItem(String key, String label, DateTime date) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          const SizedBox(width: 4),
          Text(
            '$label: ',
            style: TextStyle(fontSize: 15, color: appColor(0xFF7B6BA0), fontWeight: FontWeight.w500),
          ),
          Text(
            FormatUtils.formatDate(date),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: appColor(0xFF3A3A3A),
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: () => _selectTimelineDate(key),
            child: Padding(
              padding: EdgeInsets.all(4.0),
              child: Icon(Icons.edit, size: 14, color: appColor(0xFF9B8EC4)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRabbitNameWidget(Rabbit rabbit, {double fontSize = 16}) {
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

  // ✅ Helper widgets for the new themed layout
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
    bool capitalizeFirst = false,
  }) {
    return TextField(
      controller: controller,
      textCapitalization: capitalizeFirst ? TextCapitalization.sentences : TextCapitalization.none,
      inputFormatters: capitalizeFirst ? [CapitalizeFirstFormatter()] : null,
      keyboardType: keyboardType,
      maxLines: maxLines,
      minLines: minLines,
      textInputAction: textInputAction,
      onChanged: onChanged,
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: appColor(0xFF3A3A3C)),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
        floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
        hintText: hint,
        hintStyle: TextStyle(color: kNeutral400, fontWeight: FontWeight.w400),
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
    required DateTime value,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
          floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
          filled: true,
          fillColor: kAppCardWhite,
        ),
        child: Row(
          children: [
            Icon(Icons.calendar_today_rounded, color: appColor(0xFF4F4F56), size: 18),
            const SizedBox(width: 8),
            Text(
              FormatUtils.formatDate(value),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: appColor(0xFF4F4F56)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDoe() async {
    final picked = await showRabbitPickerBottomSheet(
      context: context,
      title: 'Select Doe',
      rabbits: _does,
      openRabbits: _openDoes,
      openSectionTitle: 'OPEN DOES',
      allSectionTitle: 'ALL OTHER DOES',
      archivedSectionTitle: 'ARCHIVED DOES',
      selectedRabbit: _selectedDoe,
    );
    if (picked != null && mounted) {
      final settings = SettingsService.instance;
      setState(() {
        _selectedDoe = picked;
        _palpationDays = picked.customPalpationDay ?? settings.palpationDays;
        _nestBoxDays = picked.customNestBoxDay ?? settings.nestBoxDays;
        _gestationDays = picked.customGestationDay ?? settings.gestationDays;
        if (!widget.isEditing) {
          _breedingNotesController.clear();
          _fallOffsController.clear();
        } else {
          if (picked.breedingNotes != null && picked.breedingNotes!.isNotEmpty) {
            _breedingNotesController.text = picked.breedingNotes!;
          }
          if (picked.fallOffs != null) {
            _fallOffsController.text = picked.fallOffs.toString();
          }
        }
        if (widget.isEditing && _selectedBuck == null && picked.lastBreedBuckId != null) {
          final foundBuck = _bucks.firstWhere(
            (b) => b.id == picked.lastBreedBuckId,
            orElse: () => Rabbit(
              id: picked.lastBreedBuckId!,
              name: picked.lastBreedBuckId!,
              type: RabbitType.buck,
              status: RabbitStatus.active,
              breed: '',
            ),
          );
          if (!_bucks.any((b) => b.id == foundBuck.id)) {
            _bucks.add(foundBuck);
          }
          _selectedBuck = foundBuck;
        }
      });
    }
  }

  Future<void> _pickBuck() async {
    final picked = await showRabbitPickerBottomSheet(
      context: context,
      title: 'Select Buck',
      rabbits: _bucks,
      allSectionTitle: 'ALL BUCKS',
      archivedSectionTitle: 'ARCHIVED BUCKS',
      selectedRabbit: _selectedBuck,
    );
    if (picked != null) {
      setState(() {
        _selectedBuck = picked;
      });
    }
  }

  Widget _buildRabbitSelectorField({
    required String label,
    required Rabbit? selectedRabbit,
    required VoidCallback onTap,
    required IconData prefixIcon,
    required Color prefixColor,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
          floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          prefixIcon: Icon(prefixIcon, color: prefixColor, size: 20),
          suffixIcon: Icon(Icons.arrow_drop_down, color: appColor(0xFF4F4F56)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
          filled: true,
          fillColor: kAppCardWhite,
        ),
        child: selectedRabbit != null
            ? _buildRabbitNameWidget(selectedRabbit, fontSize: 15)
            : Text(
                label.startsWith('Select ') ? label : 'Select $label',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w400, color: kNeutral400),
              ),
      ),
    );
  }

  Widget _buildDropdownField<T>({
    required String label,
    required T? value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
    required IconData prefixIcon,
    DropdownButtonBuilder? selectedItemBuilder,
  }) {
    return DropdownButtonFormField<T>(
      value: value,
      items: items,
      selectedItemBuilder: selectedItemBuilder,
      onChanged: onChanged,
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: appColor(0xFF3A3A3C)),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
        floatingLabelStyle: TextStyle(color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600, fontSize: 17),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        prefixIcon: Icon(prefixIcon, color: appColor(0xFF4F4F56), size: 20),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kLilacLight)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 1.5)),
        filled: true,
        fillColor: kAppCardWhite,
      ),
      icon: Icon(Icons.arrow_drop_down, color: appColor(0xFF4F4F56)),
    );
  }

  Future<void> _selectDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _breedDate,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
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
                if (states.contains(WidgetState.selected)) {
                  return appColor(0xFF8B5CF6);
                }
                return null;
              }),
              todayForegroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return Colors.white;
                }
                return appColor(0xFF8B5CF6);
              }),
              dayForegroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return Colors.white;
                }
                if (states.contains(WidgetState.disabled)) {
                  return appColor(0xFFC7C7CC);
                }
                return appColor(0xFF2C2C2E);
              }),
              dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return appColor(0xFF8B5CF6);
                }
                return null;
              }),
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _breedDate = picked);
    }
  }

  Future<void> _saveBreeding() async {
    final doeToBreed = widget.doe ?? _selectedDoe;
    if (doeToBreed == null || _selectedBuck == null) return;

    setState(() => _isSaving = true);

    try {
      await _db.logBreeding(
        doeToBreed.id,
        _selectedBuck!.id,
        _breedDate,
        _gestationDays,
        customPalpationDays: _palpationDays,
        customNestBoxDays: _nestBoxDays,
        fallOffs: int.tryParse(_fallOffsController.text),
        breedingNotes: _breedingNotesController.text,
      );

      if (widget.deleteBreedingPlanId != null) {
        await _db.deleteBreedingPlan(widget.deleteBreedingPlanId!);
      }

      // Call callback FIRST to trigger parent refresh
      widget.onComplete();

      // Then close this modal
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }
}