import '../utils/capitalize_first_formatter.dart';
import 'package:flutter/material.dart';
import '../services/appearance_service.dart';
import 'package:intl/intl.dart';
import '../models/finance_transaction.dart';
import '../models/rabbit.dart';
import '../constants/finance_categories.dart';
import '../services/format_utils.dart';
import 'modals/rabbit_picker_modal.dart';

class AddTransactionModal extends StatefulWidget {
  final Function(FinanceTransaction) onAdd;
  final List<Rabbit> rabbits;

  const AddTransactionModal({
    Key? key,
    required this.onAdd,
    required this.rabbits,
  }) : super(key: key);

  @override
  State<AddTransactionModal> createState() => _AddTransactionModalState();
}

class _AddTransactionModalState extends State<AddTransactionModal> {
  TransactionType selectedType = TransactionType.expense;
  String? selectedCategory;
  TransactionContext selectedContext = TransactionContext.general;
  String? selectedRabbit;
  String? selectedLitter;
  DateTime selectedDate = DateTime.now();
  bool isVirtual = false;
  bool enableBatch = false;

  final TextEditingController amountController = TextEditingController();
  final TextEditingController notesController = TextEditingController();
  final TextEditingController entityController = TextEditingController();

  List<TransactionCategory> get availableCategories {
    return FinanceCategories.getByType(selectedType);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: kAppCardWhite,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        children: [
          _buildHeader(),
          Divider(),
          Expanded(
            child: ListView(
              padding: EdgeInsets.all(20),
              children: [
                _buildTypeSelector(),
                SizedBox(height: 20),
                _buildCategoryGrid(),
                SizedBox(height: 20),
                _buildAmountField(),
                SizedBox(height: 20),
                _buildDatePicker(),
                SizedBox(height: 20),
                _buildContextSelector(),
                if (selectedContext != TransactionContext.general) ...[
                  SizedBox(height: 20),
                  _buildEntitySelector(),
                ],
                SizedBox(height: 20),
                _buildNotesField(),
                SizedBox(height: 20),
                _buildVirtualToggle(),
                if (selectedType == TransactionType.income && selectedContext == TransactionContext.kit) ...[
                  SizedBox(height: 20),
                  _buildBatchToggle(),
                ],
              ],
            ),
          ),
          _buildFooter(),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'New Transaction',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: appColor(0xFF2E2441),
              ),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Transaction Type',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildTypeButton(
                'Income',
                Icons.add_circle,
                TransactionType.income,
                appColor(0xFF2F855A),
              ),
            ),
            SizedBox(width: 12),
            Expanded(
              child: _buildTypeButton(
                'Expense',
                Icons.remove_circle,
                TransactionType.expense,
                appColor(0xFFC53030),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTypeButton(String label, IconData icon, TransactionType type, Color color) {
    bool isSelected = selectedType == type;
    return GestureDetector(
      onTap: () {
        setState(() {
          selectedType = type;
          selectedCategory = null;
        });
      },
      child: Container(
        padding: EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: isSelected ? color.withOpacity(0.1) : kAppCardWhite,
          border: Border.all(
            color: isSelected ? color : appSurface(0xFFE9E9E7),
            width: isSelected ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: isSelected ? color : appColor(0xFF787774), size: 20),
            SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isSelected ? color : appColor(0xFF37352F),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryGrid() {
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
        SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            childAspectRatio: 1,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: availableCategories.length,
          itemBuilder: (context, index) {
            final category = availableCategories[index];
            bool isSelected = selectedCategory == category.key;
            final color = selectedType == TransactionType.income ? appColor(0xFF2F855A) : appColor(0xFFC53030);

            return GestureDetector(
              onTap: () {
                setState(() {
                  selectedCategory = category.key;
                  if (category.isVirtual) {
                    isVirtual = true;
                  }
                });
              },
              child: Container(
                decoration: BoxDecoration(
                  color: isSelected ? color.withOpacity(0.1) : appSurface(0xFFF7F7F5),
                  border: Border.all(
                    color: isSelected ? color : appSurface(0xFFE9E9E7),
                    width: isSelected ? 2 : 1,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _getCategoryIcon(category.icon),
                      color: isSelected ? color : appColor(0xFF787774),
                      size: 28,
                    ),
                    SizedBox(height: 6),
                    Text(
                      category.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                        color: isSelected ? color : appColor(0xFF37352F),
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            );
          },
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
        const SizedBox(height: 8),
        TextField(
          controller: amountController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF2E2441),
          ),
          decoration: InputDecoration(
            prefixIcon: Icon(Icons.attach_money, color: appColor(0xFF787774)),
            hintText: '0.00',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: appSurface(0xFFE9E9E7)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 2),
            ),
          ),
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
        const SizedBox(height: 8),
        InkWell(
          onTap: () async {
            final DateTime? picked = await showDatePicker(
              context: context,
              initialDate: selectedDate,
              firstDate: DateTime(2020),
              lastDate: DateTime.now(),
              builder: (context, child) {
                if (isAppDark) return child!;
        return Theme(
                  data: Theme.of(context).copyWith(
                    colorScheme: ColorScheme.light(
                      primary: appColor(0xFF7B6BA0),
                    ),
                  ),
                  child: child!,
                );
              },
            );
            if (picked != null) {
              setState(() {
                selectedDate = picked;
              });
            }
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              border: Border.all(color: appSurface(0xFFE9E9E7)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.calendar_today_rounded, color: appColor(0xFF4F4F56), size: 18),
                const SizedBox(width: 10),
                Text(
                  FormatUtils.formatDate(selectedDate),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: appColor(0xFF4F4F56),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickRabbit() async {
    final selected = selectedRabbit != null
        ? widget.rabbits.where((r) => r.id == selectedRabbit).firstOrNull
        : null;
    final picked = await showRabbitPickerBottomSheet(
      context: context,
      title: 'Select Rabbit',
      rabbits: widget.rabbits,
      selectedRabbit: selected,
    );
    if (picked != null) {
      setState(() {
        selectedRabbit = picked.id;
      });
    }
  }

  Widget _buildRabbitNameWidget(Rabbit rabbit, {double fontSize = 14}) {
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

  Widget _buildContextSelector() {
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
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _buildContextChip('General', Icons.home, TransactionContext.general),
            _buildContextChip('Rabbit', Icons.pets, TransactionContext.rabbit),
            _buildContextChip('Litter', Icons.account_tree, TransactionContext.litter),
            _buildContextChip('Kit', Icons.sell, TransactionContext.kit),
          ],
        ),
      ],
    );
  }

  Widget _buildContextChip(String label, IconData icon, TransactionContext context) {
    bool isSelected = selectedContext == context;
    return GestureDetector(
      onTap: () {
        setState(() {
          selectedContext = context;
          selectedRabbit = null;
          selectedLitter = null;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? appSurface(0xFFEDE9FE) : appSurface(0xFFF7F7F5),
          border: Border.all(
            color: isSelected ? appSurface(0xFF7B6BA0) : appSurface(0xFFE9E9E7),
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? appColor(0xFF7B6BA0) : appColor(0xFF787774),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isSelected ? appColor(0xFF7B6BA0) : appColor(0xFF37352F),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEntitySelector() {
    Rabbit? selRabbit;
    if (selectedRabbit != null) {
      final matches = widget.rabbits.where((r) => r.id == selectedRabbit).toList();
      if (matches.isNotEmpty) selRabbit = matches.first;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          selectedContext == TransactionContext.rabbit
              ? 'Select Rabbit'
              : selectedContext == TransactionContext.litter
                  ? 'Select Litter'
                  : 'Select Kit',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: appColor(0xFF4F4F56),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 8),
        if (selectedContext == TransactionContext.rabbit)
          InkWell(
            onTap: _pickRabbit,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                border: Border.all(color: appSurface(0xFFE9E9E7)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: selRabbit != null
                        ? _buildRabbitNameWidget(selRabbit, fontSize: 15)
                        : Text('Select rabbit', style: TextStyle(color: appColor(0xFF787880), fontSize: 15)),
                  ),
                  Icon(Icons.arrow_drop_down, color: appColor(0xFF4F4F56)),
                ],
              ),
            ),
          )
        else
          DropdownButtonFormField<String>(
            value: selectedRabbit,
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: appSurface(0xFFE9E9E7)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 2),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            ),
            hint: const Text('Select...', style: TextStyle(fontSize: 15)),
            items: widget.rabbits.map((rabbit) {
              return DropdownMenuItem(
                value: rabbit.id,
                child: Text('${rabbit.name} (${rabbit.id})', style: const TextStyle(fontSize: 15)),
              );
            }).toList(),
            onChanged: (value) {
              setState(() {
                selectedRabbit = value;
              });
            },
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
        const SizedBox(height: 8),
        TextField(
          controller: notesController,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [CapitalizeFirstFormatter()],
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: appColor(0xFF4F4F56)),
          decoration: InputDecoration(
            hintText: 'Add notes...',
            hintStyle: TextStyle(fontSize: 15, color: appColor(0xFF787880)),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: appSurface(0xFFE9E9E7)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: appSurface(0xFF7B6BA0), width: 2),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVirtualToggle() {
    return Container(
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: appSurface(0xFFF7F7F5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Virtual Transaction',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: appColor(0xFF37352F),
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Track value without affecting balance',
                  style: TextStyle(
                    fontSize: 12,
                    color: appColor(0xFF787774),
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: isVirtual,
            onChanged: (value) {
              setState(() {
                isVirtual = value;
              });
            },
            activeColor: appColor(0xFF7B6BA0),
          ),
        ],
      ),
    );
  }

  Widget _buildBatchToggle() {
    return Container(
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: appSurface(0xFFEDE9FE),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.layers, size: 16, color: appColor(0xFF7B6BA0)),
                    SizedBox(width: 6),
                    Text(
                      'Batch Entry',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: appColor(0xFF7B6BA0),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 2),
                Text(
                  'Apply to all kits in litter',
                  style: TextStyle(
                    fontSize: 12,
                    color: appColor(0xFF787774),
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: enableBatch,
            onChanged: (value) {
              setState(() {
                enableBatch = value;
              });
            },
            activeColor: appColor(0xFF7B6BA0),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter() {
    bool canSave = selectedCategory != null && amountController.text.isNotEmpty;

    return Container(
      padding: EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: appSurface(0xFFE9E9E7))),
        color: appSurface(0xFFF7F7F5),
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context),
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.symmetric(vertical: 14),
                side: BorderSide(color: appSurface(0xFFE9E9E7)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                'Cancel',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: appColor(0xFF37352F),
                ),
              ),
            ),
          ),
          SizedBox(width: 12),
          Expanded(
            child: ElevatedButton(
              onPressed: canSave ? _saveTransaction : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: appSurface(0xFF7B6BA0),
                disabledBackgroundColor: appSurface(0xFFE9E9E7),
                padding: EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                'Add Transaction',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _saveTransaction() {
    if (selectedCategory == null || amountController.text.isEmpty) return;

    final transaction = FinanceTransaction(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      date: selectedDate,
      type: selectedType,
      category: selectedCategory!,
      amount: double.parse(amountController.text),
      context: selectedContext,
      entity: selectedContext == TransactionContext.general ? 'General Herd' : 'Entity Name', // Get from selected rabbit/litter/kit
      entityId: selectedRabbit ?? 'GEN',
      litterId: selectedLitter,
      sub: notesController.text.isNotEmpty ? notesController.text : null,
      batchId: enableBatch ? 'B${DateTime.now().millisecondsSinceEpoch}' : null,
      isVirtual: isVirtual,
    );

    widget.onAdd(transaction);
    Navigator.pop(context);
  }

  IconData _getCategoryIcon(String iconName) {
    switch (iconName) {
      case 'sell':
        return Icons.sell;
      case 'restaurant':
        return Icons.restaurant;
      case 'male':
        return Icons.male;
      case 'person_remove':
        return Icons.person_remove;
      case 'grass':
        return Icons.grass;
      case 'paid':
        return Icons.paid;
      case 'grain':
        return Icons.grain;
      case 'medical_services':
        return Icons.medical_services;
      case 'build':
        return Icons.build;
      case 'emoji_events':
        return Icons.emoji_events;
      case 'forest':
        return Icons.forest;
      case 'local_hospital':
        return Icons.local_hospital;
      case 'inventory_2':
        return Icons.inventory_2;
      default:
        return Icons.receipt;
    }
  }

  @override
  void dispose() {
    amountController.dispose();
    notesController.dispose();
    entityController.dispose();
    super.dispose();
  }
}