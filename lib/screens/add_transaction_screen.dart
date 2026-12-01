import '../utils/capitalize_first_formatter.dart';
import 'package:flutter/material.dart';
import '../services/appearance_service.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:intl/intl.dart';
import '../models/transaction.dart';
import '../models/rabbit.dart';
import '../models/litter.dart';
import '../services/database_service.dart';
import '../services/format_utils.dart';
import '../constants/app_colors.dart';
import '../widgets/modals/rabbit_picker_modal.dart';

class AddTransactionScreen extends StatefulWidget {
  final Transaction? transaction;

  const AddTransactionScreen({this.transaction});

  @override
  _AddTransactionScreenState createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  final DatabaseService _db = DatabaseService();
  final _formKey = GlobalKey<FormState>();

  // Form state
  TransactionType _type = TransactionType.income;
  TransactionCategory? _category = TransactionCategory.litterSale;
  LinkType _linkType = LinkType.general;

  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _notesController = TextEditingController();

  DateTime _date = DateTime.now();
  String? _selectedRabbitId;
  String? _selectedLitterId;
  String? _selectedKitId;
  String? _selectedKitKey;

  // Data lists
  List<Rabbit> _rabbits = [];
  List<Litter> _litters = [];
  bool _isLoading = true;
  bool _isEditing = false;

  @override
  void initState() {
    super.initState();
    _isEditing = widget.transaction != null;
    _loadData();

    if (_isEditing) {
      _populateForm();
    }
  }

  void _populateForm() {
    final t = widget.transaction!;
    _type = t.type;
    _category = t.category;
    _linkType = t.linkType;
    _amountController.text = t.amount.toStringAsFixed(2);
    _descriptionController.text = t.description ?? '';
    _notesController.text = t.notes ?? '';
    _date = t.date;
    _selectedRabbitId = t.rabbitId;
    _selectedLitterId = t.litterId;
    _selectedKitId = t.kitId;
    if (t.litterId != null && t.kitId != null) {
      _selectedKitKey = '${t.litterId}_${t.kitId}';
    }
  }

  Future<void> _loadData() async {
    try {
      final rabbits = await _db.getAllRabbits();
      final litters = await _db.getLitters();
      final activeRabbits = rabbits.where((r) => r.status != RabbitStatus.archived).toList();
      activeRabbits.sort((a, b) {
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

      setState(() {
        _rabbits = activeRabbits;
        _litters = litters;
        _isLoading = false;
      });
    } catch (e) {
      print('Error loading data: $e');
      setState(() => _isLoading = false);
    }
  }

  List<TransactionCategory> get _availableCategories {
    if (_type == TransactionType.income) {
      return Transaction.incomeCategories;
    } else {
      return Transaction.expenseCategories;
    }
  }

  List<Map<String, dynamic>> get _availableWeanedKits {
    final List<Map<String, dynamic>> result = [];
    final today = DateTime.now();
    for (final litter in _litters) {
      final ageInDays = litter.dob != null ? today.difference(litter.dob).inDays : litter.ageDays;
      for (final kit in litter.kits) {
        final st = kit.status.toLowerCase();
        if (st == 'weaned' || st == 'growout' || ageInDays >= 49) {
          if (st != 'sold' && st != 'died' && st != 'dead' && st != 'archived') {
            final dam = litter.doeName.isNotEmpty ? litter.doeName : litter.dam;
            result.add({
              'litterId': litter.id,
              'kitId': kit.id,
              'key': '${litter.id}_${kit.id}',
              'label': 'Kit ${litter.id}-${kit.id} ($dam • ${kit.color} ${kit.sex})',
            });
          }
        }
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: appSurface(0xFFEEDAFE),
      appBar: AppBar(
        backgroundColor: appSurface(0xFFE6BEFE),
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(PhosphorIcons.x(PhosphorIconsStyle.bold), color: kLilacText),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          _isEditing ? 'Edit Transaction' : 'New Transaction',
          style: TextStyle(
            color: kLilacText,
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation<Color>(kLilacDeep)))
          : GestureDetector(
              onTap: () => FocusScope.of(context).unfocus(),
              behavior: HitTestBehavior.opaque,
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  children: [
                    // Income/Expense toggle
                    _buildTypeToggle(),
                    const SizedBox(height: 16),

                    // Category dropdown
                    _buildCategoryDropdown(),
                    const SizedBox(height: 16),

                    // Link type selector
                    _buildLinkTypeSelector(),
                    const SizedBox(height: 16),

                    // Rabbit/Kit selector based on link type
                    if (_linkType == LinkType.rabbit) ...[
                      _buildRabbitSelector(),
                      const SizedBox(height: 16),
                    ],
                    if (_linkType == LinkType.kit) ...[
                      _buildKitSelector(),
                      const SizedBox(height: 16),
                    ],

                    // Amount & Date side-by-side
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _buildAmountField()),
                        const SizedBox(width: 12),
                        Expanded(child: _buildDatePicker()),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Description
                    _buildDescriptionField(),
                    const SizedBox(height: 16),

                    // Notes
                    _buildNotesField(),
                    const SizedBox(height: 28),

                    // Save button
                    _buildSaveButton(),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildTypeToggle() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: appSurface(0xFFD6CEE2)),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() {
                _type = TransactionType.income;
                _category = TransactionCategory.litterSale;
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: _type == TransactionType.income ? appSurface(0xFFE5E5EA) : Colors.transparent,
                  borderRadius: BorderRadius.circular(100),
                  boxShadow: _type == TransactionType.income 
                    ? [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 4, offset: const Offset(0, 2))]
                    : null,
                ),
                child: Center(
                  child: Text(
                    'Income',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _type == TransactionType.income ? appColor(0xFF2C2C2E) : appColor(0xFF787880),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() {
                _type = TransactionType.expense;
                _category = TransactionCategory.feedHay; // Default expense to Feed / hay
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: _type == TransactionType.expense ? appSurface(0xFFE5E5EA) : Colors.transparent,
                  borderRadius: BorderRadius.circular(100),
                  boxShadow: _type == TransactionType.expense 
                    ? [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 4, offset: const Offset(0, 2))]
                    : null,
                ),
                child: Center(
                  child: Text(
                    'Expense',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _type == TransactionType.expense ? appColor(0xFF2C2C2E) : appColor(0xFF787880),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryDropdown() {
    return Column(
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
        const SizedBox(height: 4),
        Container(
          decoration: BoxDecoration(
            color: kAppCardWhite,
            border: Border.all(color: appSurface(0xFFD6CEE2)),
            borderRadius: BorderRadius.circular(14),
          ),
          child: DropdownButtonFormField<TransactionCategory>(
            value: _category,
            dropdownColor: kAppCardWhite,
            borderRadius: BorderRadius.circular(12),
            icon: Icon(Icons.keyboard_arrow_down, color: appColor(0xFF4A3E6D)),
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            hint: Text('Select category', style: TextStyle(color: appColor(0xFF787880), fontSize: 15)),
            selectedItemBuilder: (BuildContext context) {
              return _availableCategories.map((cat) {
                final categoryName = Transaction(
                  id: '',
                  type: _type,
                  category: cat,
                  amount: 0,
                  date: DateTime.now(),
                ).categoryName;
                return Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    categoryName,
                    style: TextStyle(fontSize: 15, color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600),
                  ),
                );
              }).toList();
            },
            items: _availableCategories.asMap().entries.map((entry) {
              final idx = entry.key;
              final cat = entry.value;
              final isAlt = idx % 2 == 1;
              final categoryName = Transaction(
                id: '',
                type: _type,
                category: cat,
                amount: 0,
                date: DateTime.now(),
              ).categoryName;

              return DropdownMenuItem<TransactionCategory>(
                value: cat,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: isAlt ? appSurface(0xFFF6F0FD) : kAppCardWhite,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    categoryName,
                    style: TextStyle(fontSize: 15, color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600),
                  ),
                ),
              );
            }).toList(),
            onChanged: (value) {
              setState(() {
                _category = value;
              });
            },
            validator: (value) => value == null ? 'Please select a category' : null,
          ),
        ),
      ],
    );
  }

  Widget _buildLinkTypeSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Link to',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: kAppCardWhite,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: appSurface(0xFFD6CEE2)),
          ),
          child: Row(
            children: [
              _buildLinkTypeChip(LinkType.general, 'General'),
              _buildLinkTypeChip(LinkType.rabbit, 'Rabbit'),
              _buildLinkTypeChip(LinkType.kit, 'Kit'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLinkTypeChip(LinkType type, String label) {
    final isSelected = _linkType == type;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          _linkType = type;
          _selectedRabbitId = null;
          _selectedLitterId = null;
          _selectedKitId = null;
          _selectedKitKey = null;
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? appSurface(0xFFE5E5EA) : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: isSelected
              ? [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 4, offset: const Offset(0, 2))]
              : null,
            border: Border.all(color: isSelected ? appSurface(0xFFD1D1D6) : Colors.transparent),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                color: isSelected ? appColor(0xFF4F4F56) : appColor(0xFF787880),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickRabbit() async {
    final selected = _selectedRabbitId != null
        ? _rabbits.where((r) => r.id == _selectedRabbitId).firstOrNull
        : null;
    final picked = await showRabbitPickerBottomSheet(
      context: context,
      title: 'Select Rabbit',
      rabbits: _rabbits,
      selectedRabbit: selected,
    );
    if (picked != null) {
      setState(() {
        _selectedRabbitId = picked.id;
      });
    }
  }

  Widget _buildRabbitNameWidget(Rabbit rabbit, {double fontSize = 15}) {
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

  Widget _buildRabbitSelector() {
    Rabbit? selectedRabbit;
    if (_selectedRabbitId != null) {
      final matches = _rabbits.where((r) => r.id == _selectedRabbitId).toList();
      if (matches.isNotEmpty) selectedRabbit = matches.first;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Select Rabbit',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        InkWell(
          onTap: _pickRabbit,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              border: Border.all(color: appSurface(0xFFD6CEE2)),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: selectedRabbit != null
                      ? _buildRabbitNameWidget(selectedRabbit, fontSize: 15)
                      : Text(
                          'Select rabbit',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                            color: appColor(0xFF787880),
                          ),
                        ),
                ),
                Icon(Icons.arrow_drop_down, color: appColor(0xFF4F4F56)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildKitSelector() {
    final kits = _availableWeanedKits;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Select Weaned Kit',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        Container(
          decoration: BoxDecoration(
            color: kAppCardWhite,
            border: Border.all(color: appSurface(0xFFD6CEE2)),
            borderRadius: BorderRadius.circular(14),
          ),
          child: DropdownButtonFormField<String>(
            value: _selectedKitKey,
            dropdownColor: kAppCardWhite,
            borderRadius: BorderRadius.circular(12),
            icon: Icon(Icons.keyboard_arrow_down, color: appColor(0xFF4A3E6D)),
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            hint: Text('Select weaned kit', style: TextStyle(color: appColor(0xFF787880), fontSize: 15)),
            selectedItemBuilder: (BuildContext context) {
              return kits.map((item) {
                return Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    item['label'] as String,
                    style: TextStyle(fontSize: 15, color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList();
            },
            items: kits.asMap().entries.map((entry) {
              final idx = entry.key;
              final item = entry.value;
              final isAlt = idx % 2 == 1;
              return DropdownMenuItem<String>(
                value: item['key'] as String,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: isAlt ? appSurface(0xFFF6F0FD) : kAppCardWhite,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    item['label'] as String,
                    style: TextStyle(fontSize: 15, color: appColor(0xFF4F4F56), fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              );
            }).toList(),
            onChanged: (value) {
              if (value != null) {
                final match = kits.firstWhere((k) => k['key'] == value);
                setState(() {
                  _selectedKitKey = value;
                  _selectedLitterId = match['litterId'] as String;
                  _selectedKitId = match['kitId'] as String;
                });
              }
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAmountField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Amount',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        TextFormField(
          controller: _amountController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            filled: true,
            fillColor: kAppCardWhite,
            prefixText: '${FormatUtils.currencySymbol} ',
            prefixStyle: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: _type == TransactionType.income ? kBlueDeep : kPinkDeep,
            ),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: _type == TransactionType.income ? kBlueDeep : kPinkDeep,
                width: 2,
              ),
            ),
          ),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: _type == TransactionType.income ? kBlueDeep : kPinkDeep,
            letterSpacing: -0.5,
          ),
          validator: (value) {
            if (value == null || value.isEmpty) {
              return 'Please enter an amount';
            }
            if (double.tryParse(value) == null) {
              return 'Please enter a valid number';
            }
            return null;
          },
        ),
      ],
    );
  }

  Widget _buildDatePicker() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Date',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        GestureDetector(
          onTap: _selectDate,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: kAppCardWhite,
              border: Border.all(color: appSurface(0xFFD6CEE2)),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(Icons.calendar_today_rounded, color: appColor(0xFF4F4F56), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    FormatUtils.formatDate(_date),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: appColor(0xFF4F4F56),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );

    if (picked != null) {
      setState(() => _date = picked);
    }
  }

  Widget _buildDescriptionField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Description',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        TextFormField(
          controller: _descriptionController,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [CapitalizeFirstFormatter()],
          decoration: InputDecoration(
            filled: true,
            fillColor: kAppCardWhite,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: kLilacLight, width: 2),
            ),
          ),
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: appColor(0xFF4F4F56)),
        ),
      ],
    );
  }

  Widget _buildNotesField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Notes',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        TextFormField(
          controller: _notesController,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [CapitalizeFirstFormatter()],
          maxLines: 2,
          decoration: InputDecoration(
            filled: true,
            fillColor: kAppCardWhite,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: appSurface(0xFFD6CEE2)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: kLilacLight, width: 2),
            ),
          ),
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: appColor(0xFF4F4F56)),
        ),
      ],
    );
  }

  Widget _buildSaveButton() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: kLilacDeep.withOpacity(0.2),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: _saveTransaction,
        style: ElevatedButton.styleFrom(
          backgroundColor: kLilacDeep,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 18),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: Text(
          _isEditing ? 'Update Transaction' : 'Save Transaction',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
      ),
    );
  }

  Future<void> _saveTransaction() async {
    if (!_formKey.currentState!.validate()) return;
    if (_category == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Please select a category')),
      );
      return;
    }

    try {
      final amount = double.parse(_amountController.text);

      final transaction = Transaction(
        id: _isEditing ? widget.transaction!.id : 'txn_${DateTime.now().millisecondsSinceEpoch}',
        type: _type,
        category: _category!,
        amount: amount,
        date: _date,
        description: _descriptionController.text.isEmpty ? null : _descriptionController.text,
        notes: _notesController.text.isEmpty ? null : _notesController.text,
        linkType: _linkType,
        rabbitId: _selectedRabbitId,
        litterId: _selectedLitterId,
        kitId: _selectedKitId,
      );

      if (_isEditing) {
        await _db.updateTransaction(transaction);
      } else {
        await _db.insertTransaction(transaction);
      }

      Navigator.pop(context, true);
    } catch (e) {
      print('Error saving transaction: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error saving transaction: $e')),
      );
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    _notesController.dispose();
    super.dispose();
  }
}