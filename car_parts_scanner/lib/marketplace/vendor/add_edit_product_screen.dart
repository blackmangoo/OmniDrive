import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../marketplace_constants.dart';
import '../marketplace_models.dart';
import '../marketplace_service.dart';
import '../../core/motion/motion_tappable.dart';
import 'package:car_parts_scanner/core/theme/app_colors.dart';



class AddEditProductScreen extends StatefulWidget {
  final Product? product; // null = add new
  const AddEditProductScreen({super.key, this.product});
  @override
  State<AddEditProductScreen> createState() => _AddEditProductScreenState();
}

class _AddEditProductScreenState extends State<AddEditProductScreen> {
  final _formKey    = GlobalKey<FormState>();
  final _nameCtrl   = TextEditingController();
  final _priceCtrl  = TextEditingController();
  final _cmpCtrl    = TextEditingController();
  final _stockCtrl  = TextEditingController();
  final _descCtrl   = TextEditingController();
  final _skuCtrl    = TextEditingController();
  final _carCtrl    = TextEditingController();
  bool _loading = false;
  bool _isActive = true;
  List<String> _existingImages = [];
  final List<File> _newImages = [];
  List<Category> _categories = [];
  String? _selectedCategoryId;
  List<String> _compatibleCars = [];

  static const _commonCarModels = [
    'Universal',
    'Honda Civic',
    'Honda City',
    'Toyota Corolla',
    'Toyota Yaris',
    'Suzuki Alto',
    'Suzuki Swift',
    'Suzuki Cultus',
  ];

  bool get isEditing => widget.product != null;

  @override
  void initState() {
    super.initState();
    _loadCategories();
    if (isEditing) {
      final p = widget.product!;
      _nameCtrl.text  = p.name;
      _priceCtrl.text = p.price.toStringAsFixed(0);
      _cmpCtrl.text   = p.comparePrice?.toStringAsFixed(0) ?? '';
      _stockCtrl.text = '${p.stockQuantity}';
      _descCtrl.text  = p.description ?? '';
      _skuCtrl.text   = p.sku ?? '';
      _isActive       = p.isActive;
      _existingImages = List.from(p.images);
      _selectedCategoryId = p.categoryId;
      _compatibleCars = List.from(p.compatibleCars);
    }
  }

  @override
  void dispose() {
    for (final c in [_nameCtrl, _priceCtrl, _cmpCtrl, _stockCtrl, _descCtrl, _skuCtrl, _carCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  void _addCarModelsFromInput() {
    final raw = _carCtrl.text.trim();
    if (raw.isEmpty) return;
    final parts = raw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty);
    setState(() {
      for (final model in parts) {
        final exists = _compatibleCars.any((c) => c.toLowerCase() == model.toLowerCase());
        if (!exists) _compatibleCars.add(model);
      }
      _carCtrl.clear();
    });
  }

  Future<void> _loadCategories() async {
    final cats = await MarketplaceService.fetchCategories();
    if (mounted) setState(() => _categories = List<Category>.from(cats));
  }

  Future<void> _pickImages() async {
    final picked = await ImagePicker().pickMultiImage();
    setState(() => _newImages.addAll(picked.map((f) => File(f.path))));
  }

  Future<void> _save() async {
    _addCarModelsFromInput();
    if (!_formKey.currentState!.validate()) return;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _loading = true);

    try {
      final List<String> uploadedUrls = [];
      for (final file in _newImages) {
        final url = await MarketplaceService.uploadProductImage(file);
        if (url != null) uploadedUrls.add(url);
      }

      final allImages = [..._existingImages, ...uploadedUrls];

      final data = {
        'name':           _nameCtrl.text.trim(),
        'price':          double.tryParse(_priceCtrl.text) ?? 0,
        'compare_price':  _cmpCtrl.text.isEmpty ? null : double.tryParse(_cmpCtrl.text),
        'stock_quantity': int.tryParse(_stockCtrl.text) ?? 0,
        'description':    _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
        'sku':            _skuCtrl.text.trim().isEmpty ? null : _skuCtrl.text.trim(),
        'is_active':      _isActive,
        'category_id':    _selectedCategoryId,
        'images':         allImages,
        'compatible_cars': _compatibleCars,
      };

      if (isEditing) {
        await MarketplaceService.updateProduct(widget.product!.id, data);
      } else {
        await MarketplaceService.createProduct(data);
      }

      nav.pop();
      messenger.showSnackBar(SnackBar(
        content: Text(isEditing ? 'Product updated!' : 'Product added!',
            style: GoogleFonts.inter()),
        backgroundColor: kSuccess, behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text('Failed: $e'), backgroundColor: kError, behavior: SnackBarBehavior.floating));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg, elevation: 0,
        leading: TappableScale(
          onTap: () => Navigator.pop(context),
          child: Icon(Icons.arrow_back_ios_new_rounded, color: AppColors.textSecondary, size: 20),
        ),
        title: Text(isEditing ? 'Edit Product' : 'Add Product',
            style: GoogleFonts.inter(color: AppColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
        actions: [
          if (isEditing)
            TappableScale(
              onTap: () async {
                final nav = Navigator.of(context);
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    backgroundColor: kSurface,
                    title: Text('Delete Product?', style: GoogleFonts.inter(color: AppColors.textPrimary)),
                    content: Text('This cannot be undone.', style: GoogleFonts.inter(color: AppColors.textMuted)),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel', style: GoogleFonts.inter(color: AppColors.textMuted))),
                      ElevatedButton(onPressed: () => Navigator.pop(context, true), style: ElevatedButton.styleFrom(backgroundColor: kError), child: Text('Delete')),
                    ],
                  ),
                );
                if (confirm == true) {
                  await MarketplaceService.deleteProduct(widget.product!.id);
                  nav.pop();
                }
              },
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Icon(Icons.delete_outline_rounded, color: kError),
              ),
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Images ─────────────────────────────────────────────
                    _sectionHeader('Product Images'),
                    SizedBox(height: 10),
                    SizedBox(
                      height: 100,
                      child: ListView(scrollDirection: Axis.horizontal, children: [
                        // Existing images
                        ..._existingImages.map((url) => Stack(
                          children: [
                            Container(
                              width: 100, height: 100, margin: EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: kBorder)),
                              child: ClipRRect(borderRadius: BorderRadius.circular(12),
                                  child: CachedNetworkImage(imageUrl: url, fit: BoxFit.cover, errorWidget: (_, _, _) => Icon(Icons.broken_image, color: (AppColors.textMuted.withValues(alpha: 0.5))))),
                            ),
                            Positioned(top: 4, right: 12, child: TappableScale(
                              onTap: () => setState(() => _existingImages.remove(url)),
                              child: Container(width: 22, height: 22, decoration: BoxDecoration(color: kError, shape: BoxShape.circle),
                                  child: Icon(Icons.close, color: AppColors.textPrimary, size: 14)),
                            )),
                          ],
                        )),
                        // New images
                        ..._newImages.map((file) => Stack(
                          children: [
                            Container(
                              width: 100, height: 100, margin: EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: kAccent.withValues(alpha: 0.5))),
                              child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.file(file, fit: BoxFit.cover)),
                            ),
                            Positioned(top: 4, right: 12, child: TappableScale(
                              onTap: () => setState(() => _newImages.remove(file)),
                              child: Container(width: 22, height: 22, decoration: BoxDecoration(color: kError, shape: BoxShape.circle),
                                  child: Icon(Icons.close, color: AppColors.textPrimary, size: 14)),
                            )),
                          ],
                        )),
                        // Add button
                        TappableScale(
                          onTap: _pickImages,
                          child: Container(
                            width: 100, height: 100,
                            decoration: BoxDecoration(
                              color: kAccent.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: kAccent.withValues(alpha: 0.4), style: BorderStyle.solid),
                            ),
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(Icons.add_photo_alternate_outlined, color: kAccent, size: 28),
                              SizedBox(height: 4),
                              Text('Add', style: GoogleFonts.inter(color: kAccent, fontSize: 11)),
                            ]),
                          ),
                        ),
                      ]),
                    ),

                    SizedBox(height: 24),

                    // ── Basic Info ─────────────────────────────────────────
                    _sectionHeader('Product Information'),
                    SizedBox(height: 12),
                    _field(_nameCtrl, 'Product Name', hint: 'e.g. Front Brake Pad Set',
                        validator: (v) => v!.trim().isEmpty ? 'Required' : null),
                    SizedBox(height: 14),
                    _field(_descCtrl, 'Description (Optional)', hint: 'Describe the product...', maxLines: 3),
                    SizedBox(height: 14),
                    // Category dropdown
                    if (_categories.isNotEmpty) ...[
                      Text('Category', style: GoogleFonts.inter(color: AppColors.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                      SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: _selectedCategoryId,
                        dropdownColor: kSurface,
                        style: GoogleFonts.inter(color: AppColors.textPrimary),
                        decoration: InputDecoration(
                          filled: true, fillColor: kSurface,
                          contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kBorder)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kBorder)),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kAccent, width: 1.5)),
                        ),
                        hint: Text('Select category', style: GoogleFonts.inter(color: (AppColors.textMuted.withValues(alpha: 0.5)))),
                        items: _categories.map((cat) => DropdownMenuItem(value: cat.id, child: Text(cat.name))).toList(),
                        onChanged: (v) => setState(() => _selectedCategoryId = v),
                        validator: (v) => v == null ? 'Required' : null,
                      ),
                      SizedBox(height: 14),
                    ],
                    _field(_skuCtrl, 'SKU / Part Number (Optional)', hint: 'e.g. BRK-001'),

                    SizedBox(height: 24),

                    // ── Compatible Car Models ─────────────────────────────
                    _sectionHeader('Compatible Car Models'),
                    SizedBox(height: 6),
                    Text(
                      'Add the car models this part fits so buyers searching for their car see your listing.',
                      style: GoogleFonts.inter(color: AppColors.textMuted, fontSize: 12),
                    ),
                    SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _carCtrl,
                            style: GoogleFonts.inter(color: AppColors.textPrimary, fontSize: 14),
                            onSubmitted: (_) => _addCarModelsFromInput(),
                            decoration: InputDecoration(
                              hintText: 'e.g. Honda Civic, Toyota Corolla',
                              hintStyle: GoogleFonts.inter(color: AppColors.textMuted.withValues(alpha: 0.5)),
                              filled: true,
                              fillColor: kSurface,
                              contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kBorder)),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kBorder)),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kAccent, width: 1.5)),
                            ),
                          ),
                        ),
                        SizedBox(width: 8),
                        TappableScale(
                          onTap: _addCarModelsFromInput,
                          child: Container(
                            height: 46,
                            padding: EdgeInsets.symmetric(horizontal: 16),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: kAccent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text('Add', style: GoogleFonts.inter(color: AppColors.onAccent, fontWeight: FontWeight.w700, fontSize: 13)),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _commonCarModels.map((model) {
                        final selected = _compatibleCars.any((c) => c.toLowerCase() == model.toLowerCase());
                        return FilterChip(
                          label: Text(
                            model,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              color: selected ? AppColors.onAccent : AppColors.textSecondary,
                            ),
                          ),
                          selected: selected,
                          selectedColor: kAccent,
                          backgroundColor: kSurface,
                          checkmarkColor: AppColors.onAccent,
                          side: BorderSide(color: selected ? kAccent : kBorder),
                          onSelected: (on) {
                            setState(() {
                              if (on) {
                                if (!selected) _compatibleCars.add(model);
                              } else {
                                _compatibleCars.removeWhere((c) => c.toLowerCase() == model.toLowerCase());
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    if (_compatibleCars.any((c) => !_commonCarModels.any((m) => m.toLowerCase() == c.toLowerCase()))) ...[
                      SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _compatibleCars
                            .where((c) => !_commonCarModels.any((m) => m.toLowerCase() == c.toLowerCase()))
                            .map((car) => Chip(
                                  label: Text(car, style: GoogleFonts.inter(color: AppColors.onAccent, fontSize: 12, fontWeight: FontWeight.w600)),
                                  backgroundColor: kAccent,
                                  deleteIcon: Icon(Icons.close_rounded, size: 16, color: AppColors.onAccent),
                                  onDeleted: () => setState(() => _compatibleCars.remove(car)),
                                ))
                            .toList(),
                      ),
                    ],

                    SizedBox(height: 24),

                    // ── Pricing & Stock ────────────────────────────────────
                    _sectionHeader('Pricing & Stock'),
                    SizedBox(height: 12),
                    Row(children: [
                      Expanded(child: _field(_priceCtrl, 'Selling Price (Rs)', hint: '0', keyboardType: TextInputType.number,
                          validator: (v) => double.tryParse(v ?? '') == null ? 'Invalid' : null)),
                      SizedBox(width: 12),
                      Expanded(child: _field(_cmpCtrl, 'Original Price (Opt)', hint: '0', keyboardType: TextInputType.number)),
                    ]),
                    SizedBox(height: 14),
                    _field(_stockCtrl, 'Stock Quantity', hint: '0', keyboardType: TextInputType.number,
                        validator: (v) => int.tryParse(v ?? '') == null ? 'Invalid' : null),

                    SizedBox(height: 20),

                    // ── Active toggle ──────────────────────────────────────
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: kCardDeco(),
                      child: Row(children: [
                        Icon(Icons.visibility_rounded, color: AppColors.textMuted, size: 20),
                        SizedBox(width: 12),
                        Expanded(child: Text('Product is Active', style: GoogleFonts.inter(color: AppColors.textPrimary, fontSize: 14))),
                        Switch(value: _isActive, activeThumbColor: kAccent, activeTrackColor: kAccent.withValues(alpha: 0.3), onChanged: (v) => setState(() => _isActive = v)),
                      ]),
                    ),

                    SizedBox(height: 32),
                  ],
                ),
              ),
            ),

            // ── Save Button ────────────────────────────────────────────────
            Container(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 28),
              decoration: BoxDecoration(color: kSurface, border: Border(top: BorderSide(color: kBorder))),
              child: SizedBox(
                width: double.infinity, height: 52,
                child: TappableScale(
                  onTap: _loading ? null : _save,
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: kVendorGradient,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: _loading
                        ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: AppColors.onAccent, strokeWidth: 2.5))
                        : Text(isEditing ? 'Save Changes' : 'Add to Catalogue',
                            style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.onAccent)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController ctrl, String label, {
    String? hint, int maxLines = 1, TextInputType? keyboardType, String? Function(String?)? validator,
  }) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: GoogleFonts.inter(color: AppColors.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
    SizedBox(height: 8),
    TextFormField(
      controller: ctrl,
      maxLines: maxLines,
      keyboardType: keyboardType,
      validator: validator,
      style: GoogleFonts.inter(color: AppColors.textPrimary, fontSize: 14),
      decoration: InputDecoration(
        hintText: hint, hintStyle: GoogleFonts.inter(color: (AppColors.textMuted.withValues(alpha: 0.5))),
        filled: true, fillColor: kSurface,
        contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kBorder)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kBorder)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kAccent, width: 1.5)),
        errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kError)),
        focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: kError)),
      ),
    ),
  ]);

  Widget _sectionHeader(String t) => Row(children: [
    Container(width: 3, height: 18, decoration: BoxDecoration(color: kAccent, borderRadius: BorderRadius.circular(2))),
    SizedBox(width: 10),
    Text(t, style: GoogleFonts.inter(color: AppColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w700)),
  ]);
}
