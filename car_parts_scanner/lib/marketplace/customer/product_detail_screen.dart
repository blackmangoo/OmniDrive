import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../marketplace_constants.dart';
import '../marketplace_models.dart';
import '../marketplace_service.dart';
import '../../core/theme/app_typography.dart';
import '../../core/motion/motion_tappable.dart';
import 'package:car_parts_scanner/core/theme/app_colors.dart';



// ── Product Detail Screen (Stitch Design) ─────────────────────────────────────
class ProductDetailScreen extends StatefulWidget {
  final Product product;
  const ProductDetailScreen({super.key, required this.product});
  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  int _qty = 1;
  bool _addingToCart = false;
  bool _inWishlist = false;
  int _imageIdx = 0;
  PageController? _imgCtrl;

  @override
  void initState() {
    super.initState();
    _imgCtrl = PageController();
  }

  @override
  void dispose() { _imgCtrl?.dispose(); super.dispose(); }

  static final _specs = [
    ['Compatibility', 'OEM Verified'],
    ['Material', 'Premium Grade'],
    ['Warranty', '12 months'],
    ['Shipping', '1-3 business days'],
  ];

  Future<void> _addToCart() async {
    setState(() => _addingToCart = true);
    try {
      await MarketplaceService.addToCart(widget.product.id, quantity: _qty);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            Icon(Icons.shopping_cart_checkout_rounded,
                color: AppColors.onAccent, size: 18),
            SizedBox(width: 8),
            Text('Added to cart', style: AppTypography.label.copyWith(
              fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.onAccent)),
          ]),
          backgroundColor: kAccent,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ));
      }
    } on CartVendorMismatchException catch (e) {
      if (!mounted) return;
      final shouldReplace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: kCard,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.storefront_rounded, color: kAccent, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Replace Cart Items?', style: GoogleFonts.inter(color: AppColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          content: Text(
            'Your cart already contains parts from ${e.existingShopName}. Creating an order from ${e.newShopName} will discard your current items. Would you like to start a new cart?',
            style: GoogleFonts.inter(color: AppColors.textSecondary, fontSize: 13, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Keep Current Cart', style: GoogleFonts.inter(color: AppColors.textMuted, fontWeight: FontWeight.w600)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: kAccent,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Start New Cart', style: GoogleFonts.inter(color: AppColors.onAccent, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );

      if (shouldReplace == true) {
        await MarketplaceService.addToCart(widget.product.id, quantity: _qty, forceReplace: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Cart updated with parts from ${e.newShopName}', style: TextStyle(color: AppColors.onAccent)),
            backgroundColor: kAccent,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Could not add to cart: $e'),
          backgroundColor: kError,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _addingToCart = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final images = product.images.isNotEmpty
        ? product.images : [product.primaryImage];

    return Scaffold(
      backgroundColor: kBg,
      body: Stack(
        children: [
          CustomScrollView(
            slivers: [
              // ── Image gallery ─────────────────────────────────────────────
              SliverAppBar(
                expandedHeight: 300,
                pinned: true,
                backgroundColor: kSurface,
                leading: TappableScale(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    margin: EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.arrow_back_rounded,
                        color: kTextPrimary),
                  ),
                ),
                actions: [
                  TappableScale(
                    onTap: () => setState(() => _inWishlist = !_inWishlist),
                    child: Container(
                      margin: EdgeInsets.all(8),
                      padding: EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _inWishlist ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: _inWishlist ? kError : kTextPrimary, size: 22),
                    ),
                  ),
                  SizedBox(width: 4),
                ],
                flexibleSpace: FlexibleSpaceBar(
                  background: Stack(
                    children: [
                      Hero(
                        tag: 'product_image_${product.id}',
                        child: PageView.builder(
                          controller: _imgCtrl,
                          onPageChanged: (i) => setState(() => _imageIdx = i),
                          itemCount: images.length,
                          itemBuilder: (_, i) => images[i].isNotEmpty
                              ? Image.network(images[i], fit: BoxFit.cover,
                                  errorBuilder: (ctx, err, stack) => _ImgPlaceholder())
                              : _ImgPlaceholder(),
                        ),
                      ),
                      if (images.length > 1) Positioned(
                        bottom: 12, left: 0, right: 0,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: List.generate(images.length, (i) =>
                            AnimatedContainer(
                              duration: Duration(milliseconds: 200),
                              margin: EdgeInsets.symmetric(horizontal: 3),
                              width: i == _imageIdx ? 20 : 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: i == _imageIdx ? kAccent : AppColors.textMuted,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            )),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Product info ──────────────────────────────────────────────
              SliverToBoxAdapter(
                child: Container(
                  decoration: BoxDecoration(
                    color: kBg,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                  ),
                  padding: EdgeInsets.fromLTRB(20, 20, 20, 120),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Price & Rating row
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [
                                  Text('Rs ${product.price.toStringAsFixed(0)}',
                                    style: GoogleFonts.inter(fontSize: 24,
                                      fontWeight: FontWeight.w800, color: kAccent,
                                      letterSpacing: -0.5)),
                                  if (product.hasDiscount) ...[
                                    SizedBox(width: 8),
                                    Text('Rs ${product.comparePrice!.toStringAsFixed(0)}',
                                      style: kBody(14, color: kTextMuted).copyWith(
                                        decoration: TextDecoration.lineThrough)),
                                  ],
                                ]),
                                if (product.hasDiscount)
                                  Container(
                                    margin: EdgeInsets.only(top: 4),
                                    padding: EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: kError.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${((1 - product.price / product.comparePrice!) * 100).round()}% OFF',
                                      style: kBody(11, color: kError,
                                          fw: FontWeight.w700)),
                                  ),
                              ],
                            ),
                          ),
                          // Stock badge
                          kStatusPill(
                            product.stockQuantity > 0
                                ? 'In Stock (${product.stockQuantity})'
                                : 'Out of Stock',
                            product.stockQuantity > 0 ? kSuccess : kError,
                          ),
                        ],
                      ),
                      SizedBox(height: 12),
                      Text(product.name, style: kHeadline(20)),
                      SizedBox(height: 6),
                      if (product.vendorShopName != null)
                        Row(children: [
                          Icon(Icons.storefront_rounded, size: 14, color: kAccent),
                          SizedBox(width: 6),
                          Text(product.vendorShopName!,
                            style: kBody(13, color: kAccent, fw: FontWeight.w600)),
                        ]),
                      SizedBox(height: 16),

                      // ── Specs grid ────────────────────────────────────────
                      _SpecsGrid(specs: _specs),
                      if (product.compatibleCars.isNotEmpty) ...[
                        SizedBox(height: 18),
                        kSectionHeader('Fits Cars'),
                        SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: product.compatibleCars.map((car) => Container(
                            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: kAccent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: kAccent.withValues(alpha: 0.35)),
                            ),
                            child: Text(
                              car,
                              style: kBody(12, color: kTextPrimary, fw: FontWeight.w600),
                            ),
                          )).toList(),
                        ),
                      ],
                      SizedBox(height: 20),

                      // ── Description ───────────────────────────────────────
                      kSectionHeader('Description'),
                      SizedBox(height: 10),
                      Container(
                        padding: EdgeInsets.all(14),
                        decoration: kCardDeco(radius: 14),
                        child: Text(
                          product.description?.isNotEmpty == true
                              ? product.description!
                              : 'High-quality auto part from a verified vendor. '
                                'Designed for optimal performance and longevity.',
                          style: kBody(13, color: kTextSecondary).copyWith(height: 1.6)),
                      ),
                      SizedBox(height: 20),

                      // ── Quantity selector ─────────────────────────────────
                      kSectionHeader('Quantity'),
                      SizedBox(height: 12),
                      Row(children: [
                        Container(
                          decoration: kFieldDeco(radius: 14),
                          child: Row(children: [
                            _QtyBtn(Icons.remove_rounded, () {
                              if (_qty > 1) setState(() => _qty--);
                            }),
                            Container(
                              width: 48,
                              alignment: Alignment.center,
                              child: Text('$_qty', style: kHeadline(16)),
                            ),
                            _QtyBtn(Icons.add_rounded, () {
                              if (_qty < (product.stockQuantity > 0 
                                  ? product.stockQuantity : 99)) {
                                setState(() => _qty++);
                              }
                            }),
                          ]),
                        ),
                        SizedBox(width: 12),
                        Text('Rs ${(product.price * _qty).toStringAsFixed(0)} total',
                          style: kBody(14, color: kTextMuted)),
                      ]),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // ── Bottom add-to-cart bar ────────────────────────────────────────
          Positioned(
            bottom: 0, left: 0, right: 0,
            child: Container(
              padding: EdgeInsets.fromLTRB(
                  16, 12, 16, MediaQuery.of(context).padding.bottom + 12),
              decoration: BoxDecoration(
                color: kSurface,
                border: Border(top: BorderSide(color: kBorder)),
                boxShadow: [BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 20)],
              ),
              child: Row(children: [
                // Wishlist button
                TappableScale(
                  onTap: () => setState(() => _inWishlist = !_inWishlist),
                  child: Container(
                    width: 52, height: 52,
                    decoration: BoxDecoration(
                      color: kCard, borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: kBorder),
                    ),
                    child: Icon(
                      _inWishlist ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: _inWishlist ? kError : kTextMuted),
                  ),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: TappableScale(
                    onTap: product.stockQuantity > 0 && !_addingToCart
                        ? _addToCart : null,
                    child: AnimatedContainer(
                      duration: Duration(milliseconds: 200),
                      height: 52,
                      decoration: BoxDecoration(
                        gradient: product.stockQuantity > 0 ? kCyanGradient : null,
                        color: product.stockQuantity == 0 ? kCard : null,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: product.stockQuantity > 0
                            ? [BoxShadow(color: kAccent.withValues(alpha: 0.3),
                                blurRadius: 16, offset: Offset(0, 6))]
                            : [],
                      ),
                      child: Center(
                        child: _addingToCart
                            ? SizedBox(width: 20, height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.black))
                            : Text(
                                product.stockQuantity > 0
                                    ? 'Add to Cart' : 'Out of Stock',
                                style: GoogleFonts.inter(fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: product.stockQuantity > 0
                                      ? Colors.black : kTextMuted)),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _ImgPlaceholder extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    color: kSurface,
    child: Center(child: Icon(Icons.car_repair_rounded,
        color: kBorder, size: 64)),
  );
}

class _SpecsGrid extends StatelessWidget {
  final List<List<String>> specs;
  const _SpecsGrid({required this.specs});

  @override
  Widget build(BuildContext context) => GridView.count(
    crossAxisCount: 2, shrinkWrap: true, physics: NeverScrollableScrollPhysics(),
    childAspectRatio: 3.5, crossAxisSpacing: 8, mainAxisSpacing: 8,
    children: specs.map((s) => Container(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: kCardDeco(radius: 12),
      child: Row(children: [
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(s[0], style: kLabel(10, color: kTextMuted)),
            Text(s[1], style: kBody(12, color: kTextPrimary, fw: FontWeight.w600),
              overflow: TextOverflow.ellipsis),
          ],
        )),
      ]),
    )).toList(),
  );
}

class _QtyBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _QtyBtn(this.icon, this.onTap);

  @override
  Widget build(BuildContext context) => TappableScale(
    onTap: onTap,
    child: SizedBox(
      width: 42, height: 42,
      child: Icon(icon, color: kTextSecondary, size: 20)),
  );
}
