import 'dart:io';
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'marketplace_models.dart';

/// Thrown when adding a product from a vendor different from the one currently in cart.
class CartVendorMismatchException implements Exception {
  final String existingShopName;
  final String newShopName;
  const CartVendorMismatchException({
    required this.existingShopName,
    required this.newShopName,
  });

  @override
  String toString() =>
      'Your cart already contains parts from $existingShopName. Replace with parts from $newShopName?';
}

/// Single source of truth for all Supabase calls in the Marketplace module.
class MarketplaceService {
  static final _sb = Supabase.instance.client;
  static final String _bucket = 'product-images';
  static RealtimeChannel? _notifChannel;

  // ── Current user helpers ───────────────────────────────────────────────────
  static String get currentUserId => _sb.auth.currentUser?.id ?? '';

  static Future<AppUser?> fetchCurrentUser() async {
    try {
      final uid = currentUserId;
      if (uid.isEmpty) return null;
      final data = await _sb
          .from('user_profiles')
          .select()
          .eq('id', uid)
          .single();
      return AppUser.fromMap(data);
    } catch (e) {
      debugPrint('fetchCurrentUser error: $e');
      return null;
    }
  }

  /// Centralized, production-grade Google OAuth sign-in flow.
  /// Sets intended role into SharedPreferences, opens OAuth session,
  /// and returns true if the OAuth browser successfully launched.
  static Future<bool> signInWithGoogle({String? intendedRole}) async {
    if (intendedRole != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('pending_oauth_role', intendedRole);
      } catch (_) {}
    }
    return await _sb.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: 'omnidrive://login-callback',
      authScreenLaunchMode: LaunchMode.inAppBrowserView,
      queryParams: {
        'access_type': 'offline',
        'prompt': 'select_account',
      },
    );
  }

  /// Official Sign in with Apple flow compliant with Apple App Store Guideline 4.8.
  static Future<bool> signInWithApple({String? intendedRole}) async {
    if (intendedRole != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('pending_oauth_role', intendedRole);
      } catch (_) {}
    }
    return await _sb.auth.signInWithOAuth(
      OAuthProvider.apple,
      redirectTo: 'omnidrive://login-callback',
      authScreenLaunchMode: LaunchMode.inAppBrowserView,
    );
  }

  /// Permanently deletes the current user's profile and auth record via secure RPC,
  /// complying with Apple Guideline 5.1.1(v) and Google Play account deletion mandates.
  static Future<void> deleteUserAccount() async {
    final user = _sb.auth.currentUser;
    if (user == null) return;
    try {
      await _sb.rpc('delete_current_user');
    } catch (e) {
      debugPrint('Error invoking delete_current_user RPC: $e');
      try {
        await _sb.from('user_profiles').delete().eq('id', user.id);
      } catch (_) {}
    }
    await _sb.auth.signOut();
  }

  static Future<String> getUserRole() async {
    try {
      final user = _sb.auth.currentUser;
      if (user == null) return 'customer';

      final meta = user.userMetadata ?? {};
      final metadataRole = meta['role'] as String?;

      // Primary source: DB (populated by trigger on signup)
      String? dbRole;
      try {
        final data = await _sb
            .from('user_profiles')
            .select('role, created_at')
            .eq('id', currentUserId)
            .maybeSingle();
        dbRole = data?['role'] as String?;
      } catch (_) {}

      // Check if user selected a specific role during registration before launching OAuth
      String? pendingRole;
      try {
        final prefs = await SharedPreferences.getInstance();
        pendingRole = prefs.getString('pending_oauth_role');
        if (pendingRole != null) {
          await prefs.remove('pending_oauth_role');
        }
      } catch (_) {}

      // If DB has the role from previous session or trigger
      if (dbRole != null) {
        // Protect existing accounts from demotion: only newly registered profiles (<2 min old)
        // can adopt a pending role selected on the registration form.
        if (pendingRole != null && pendingRole != 'customer' && dbRole == 'customer') {
          try {
            final profile = await _sb.from('user_profiles').select('created_at').eq('id', currentUserId).maybeSingle();
            final createdAtStr = profile?['created_at'] as String?;
            final isNewRegistration = createdAtStr != null &&
                DateTime.now().toUtc().difference(DateTime.parse(createdAtStr).toUtc()).inMinutes < 2;

            if (isNewRegistration) {
              await _sb.from('user_profiles').update({
                'role': pendingRole,
                'is_approved': false,
              }).eq('id', currentUserId);
              dbRole = pendingRole;
              if (pendingRole == 'vendor') {
                await _sb.from('vendor_profiles').upsert({
                  'id': currentUserId,
                  'shop_name': meta['shop_name'] ?? 'My Shop',
                  'location': meta['location'] ?? '',
                  'phone': meta['phone'] ?? '',
                });
              }
            }
          } catch (e) {
            debugPrint('Error upgrading initial OAuth role: $e');
          }
        }

        final avatar = meta['avatar_url'] ?? meta['picture'];
        final displayName = meta['full_name'] ?? meta['name'] ?? meta['user_name'];
        if (avatar != null || displayName != null) {
          try {
            final existing = await _sb
                .from('user_profiles')
                .select('avatar_url, full_name')
                .eq('id', currentUserId)
                .maybeSingle();
            final currentAvatar = existing?['avatar_url'] as String?;
            final currentName = existing?['full_name'] as String?;
            final updates = <String, dynamic>{};
            if ((currentAvatar == null || currentAvatar.isEmpty) && avatar != null) {
              updates['avatar_url'] = avatar;
            }
            if ((currentName == null || currentName.isEmpty || currentName == 'User') && displayName != null) {
              updates['full_name'] = displayName;
            }
            if (updates.isNotEmpty) {
              await _sb.from('user_profiles').update(updates).eq('id', currentUserId);
            }
          } catch (_) {}
        }
        return dbRole!;
      }

      // Fallback: use pending/metadata role and create the missing profile
      final finalRole = pendingRole ?? metadataRole ?? 'customer';
      final isApproved = finalRole == 'customer' || finalRole == 'admin';
      final displayName = meta['full_name'] ?? meta['name'] ?? meta['user_name'] ?? 'User';
      final avatar = meta['avatar_url'] ?? meta['picture'];
      try {
        final profileData = <String, dynamic>{
          'id': currentUserId,
          'role': finalRole,
          'full_name': displayName,
          'phone': meta['phone'],
          'is_approved': isApproved,
        };
        if (avatar != null) {
          profileData['avatar_url'] = avatar;
        }
        await _sb.from('user_profiles').upsert(profileData);
      } catch (e) {
        debugPrint('getUserRole upsert fallback error: $e');
      }

      // Also create vendor_profiles if vendor
      if (finalRole == 'vendor') {
        try {
          await _sb.from('vendor_profiles').upsert({
            'id': currentUserId,
            'shop_name': meta['shop_name'] ?? 'My Shop',
            'location': meta['location'] ?? '',
            'phone': meta['phone'] ?? '',
          });
        } catch (e) {
          debugPrint('vendor_profiles upsert fallback error: $e');
        }
      }

      return finalRole;
    } catch (e) {
      debugPrint('getUserRole error: $e');
      return 'customer';
    }
  }

  // ── FCM Token ───────────────────────────────────────────────────────────────
  static Future<void> saveFcmToken(String token) async {
    try {
      // Save on user_profiles for all roles
      await _sb
          .from('user_profiles')
          .update({'fcm_token': token}).eq('id', currentUserId);

      final role = await getUserRole();
      if (role == 'vendor') {
        await _sb
            .from('vendor_profiles')
            .update({'fcm_token': token}).eq('id', currentUserId);
      }
    } catch (e) {
      debugPrint('saveFcmToken error: $e');
    }
  }

  // ── Realtime Notification Listener ─────────────────────────────────────────
  static void startNotificationListener(void Function(AppNotification) onNotificationReceived) {
    stopNotificationListener();
    try {
      _notifChannel = _sb
          .channel('public:notifications:user:$currentUserId')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: currentUserId,
            ),
            callback: (payload) {
              try {
                final notif = AppNotification.fromMap(payload.newRecord);
                onNotificationReceived(notif);
              } catch (e) {
                debugPrint('Error parsing realtime notification: $e');
              }
            },
          )
          .subscribe();
    } catch (e) {
      debugPrint('Error starting notification listener: $e');
    }
  }

  static void stopNotificationListener() {
    if (_notifChannel != null) {
      try {
        _sb.removeChannel(_notifChannel!);
      } catch (_) {}
      _notifChannel = null;
    }
  }

  // ── Vendor Profile ─────────────────────────────────────────────────────────
  static Future<VendorProfile?> fetchVendorProfile([String? vendorId]) async {
    try {
      final id = vendorId ?? currentUserId;
      final data = await _sb
          .from('vendor_profiles')
          .select()
          .eq('id', id)
          .single();
      return VendorProfile.fromMap(data);
    } catch (e) {
      debugPrint('fetchVendorProfile error: $e');
      return null;
    }
  }

  static Future<void> createVendorProfile({
    required String shopName,
    String? shopDescription,
    String? location,
    String? phone,
  }) async {
    await _sb.from('vendor_profiles').upsert({
      'id': currentUserId,
      'shop_name': shopName,
      'shop_description': shopDescription,
      'location': location,
    });
    if (phone != null) {
      await _sb
          .from('user_profiles')
          .update({'phone': phone, 'role': 'vendor'}).eq('id', currentUserId);
    }
  }

  static Future<void> updateVendorProfile(Map<String, dynamic> data) async {
    await _sb.from('vendor_profiles').update(data).eq('id', currentUserId);
  }

  // ── Categories ─────────────────────────────────────────────────────────────
  static Future<List<Category>> fetchCategories() async {
    try {
      final data = await _sb.from('categories').select().order('name');
      return (data as List).map((m) => Category.fromMap(m)).toList();
    } catch (e) {
      debugPrint('fetchCategories error: $e');
      return [];
    }
  }

  // ── Products (Public) ──────────────────────────────────────────────────────
  static Future<List<Product>> fetchProducts({
    String? categoryId,
    String? vendorId,
    String? searchQuery,
    String? carModel,
    bool activeOnly = true,
  }) async {
    try {
      var query = _sb.from('products').select(
            '*, vendor_profiles(shop_name, shop_logo_url), categories(name)',
          );
      if (activeOnly) query = query.eq('is_active', true);
      if (categoryId != null) query = query.eq('category_id', categoryId);
      if (vendorId != null) query = query.eq('vendor_id', vendorId);
      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        // Sanitize PostgREST filter delimiters to prevent syntax errors (PGRST100)
        final clean = searchQuery.replaceAll(RegExp(r'[,()%"]'), ' ').trim();
        if (clean.isNotEmpty) {
          query = query.or('name.ilike.%$clean%,description.ilike.%$clean%,sku.ilike.%$clean%');
        }
      }
      final data = await query.order('created_at', ascending: false);
      var prods = (data as List).map((m) => Product.fromMap(m)).toList();

      // If no exact-phrase matches and query has multiple tokens (e.g. "Brake Pad"),
      // search each term so matching part listings are returned.
      if (prods.isEmpty && searchQuery != null && searchQuery.trim().contains(' ')) {
        final sanitized = searchQuery.replaceAll(RegExp(r'[,()%"]'), ' ').trim();
        final tokens = sanitized
            .split(RegExp(r'\s+'))
            .where((t) => t.length >= 2)
            .toList();
        if (tokens.isNotEmpty) {
          final orFilters = tokens
              .map((t) => 'name.ilike.%$t%,description.ilike.%$t%,sku.ilike.%$t%')
              .join(',');
          var fallbackQuery = _sb.from('products').select(
                '*, vendor_profiles(shop_name, shop_logo_url), categories(name)',
              );
          if (activeOnly) fallbackQuery = fallbackQuery.eq('is_active', true);
          if (categoryId != null) fallbackQuery = fallbackQuery.eq('category_id', categoryId);
          if (vendorId != null) fallbackQuery = fallbackQuery.eq('vendor_id', vendorId);
          fallbackQuery = fallbackQuery.or(orFilters);
          final fallbackData = await fallbackQuery.order('created_at', ascending: false);
          prods = (fallbackData as List).map((m) => Product.fromMap(m)).toList();
        }
      }

      // Filter by compatible car model when specified
      if (carModel != null && carModel.trim().isNotEmpty) {
        final carTokens = carModel
            .toLowerCase()
            .split(RegExp(r'\s+'))
            .where((t) => t.length >= 2)
            .toList();
        if (carTokens.isNotEmpty) {
          prods = prods.where((p) {
            if (p.compatibleCars.isNotEmpty) {
              return p.compatibleCars.any((c) {
                final lc = c.toLowerCase();
                if (lc == 'universal') return true;
                return carTokens.every((t) => lc.contains(t));
              });
            }
            // Fallback for older ads without compatible_cars populated
            final haystack = '${p.name} ${p.description ?? ''}'.toLowerCase();
            return carTokens.every((t) => haystack.contains(t));
          }).toList();
        }
      }
      return prods;
    } catch (e) {
      debugPrint('fetchProducts error: $e');
      return [];
    }
  }

  static Future<Product?> fetchProduct(String productId) async {
    try {
      final data = await _sb
          .from('products')
          .select('*, vendor_profiles(shop_name, shop_logo_url), categories(name)')
          .eq('id', productId)
          .single();
      return Product.fromMap(data);
    } catch (e) {
      return null;
    }
  }

  // ── Products (Vendor CRUD) ─────────────────────────────────────────────────
  static Future<String?> uploadProductImage(File file) async {
    try {
      final ext = file.path.split('.').last;
      final path = '$currentUserId/${DateTime.now().millisecondsSinceEpoch}.$ext';
      
      Uint8List? compressedBytes;
      try {
        // Compress the image before uploading to save bandwidth & storage
        compressedBytes = await FlutterImageCompress.compressWithFile(
          file.absolute.path,
          quality: 70,
          minWidth: 1024,
          minHeight: 1024,
        );
      } catch (compressError) {
        debugPrint('[Resilient Upload] FlutterImageCompress error, falling back to original: $compressError');
      }

      if (compressedBytes != null) {
        await _sb.storage.from(_bucket).uploadBinary(path, compressedBytes);
      } else {
        await _sb.storage.from(_bucket).upload(path, file);
      }

      final url = _sb.storage.from(_bucket).getPublicUrl(path);
      return url;
    } catch (e) {
      debugPrint('uploadProductImage error: $e');
      return null;
    }
  }

  static Future<void> createProduct(Map<String, dynamic> data) async {
    await _sb.from('products').insert({...data, 'vendor_id': currentUserId});
  }

  static Future<void> updateProduct(String productId, Map<String, dynamic> data) async {
    await _sb.from('products').update(data).eq('id', productId);
  }

  static Future<void> updateStock(String productId, int newStock) async {
    await _sb
        .from('products')
        .update({'stock_quantity': newStock}).eq('id', productId);
  }

  /// Alias used by new Stitch-based vendor screens.
  static Future<void> updateProductStock(String productId, int newStock) =>
      updateStock(productId, newStock);

  /// Fetch products belonging to the currently logged-in vendor.
  static Future<List<Product>> fetchVendorProducts({String? search}) async {
    try {
      var query = _sb
          .from('products')
          .select('*, vendor_profiles(shop_name, shop_logo_url), categories(name)')
          .eq('vendor_id', currentUserId);
      if (search != null && search.isNotEmpty) {
        query = query.ilike('name', '%$search%');
      }
      final data = await query.order('created_at', ascending: false);
      return (data as List).map((m) => Product.fromMap(m)).toList();
    } catch (e) {
      debugPrint('fetchVendorProducts error: $e');
      return [];
    }
  }

  /// Fetch aggregated stats for the vendor dashboard.
  static Future<Map<String, dynamic>> fetchVendorStats() async {
    try {
      final results = await Future.wait([
        fetchVendorProfile(),
        fetchVendorOrders(),
      ]);
      final profile = results[0] as VendorProfile?;
      final orders = results[1] as List<Order>;

      final double revenue = orders
          .where((o) => o.status == 'delivered')
          .fold(0.0, (s, o) => s + o.totalAmount);
      return {
        'shop_name': profile?.shopName ?? '',
        'total_revenue': revenue,
        'total_orders': orders.length,
        'is_verified': profile?.isVerified ?? false,
      };
    } catch (e) {
      debugPrint('fetchVendorStats error: $e');
      return {'shop_name': '', 'total_revenue': 0.0, 'total_orders': 0};
    }
  }

  static Future<void> deleteProduct(String productId) async {
    await _sb.from('products').delete().eq('id', productId);
  }

  // ── Cart ───────────────────────────────────────────────────────────────────
  static Future<List<CartItem>> fetchCart() async {
    try {
      final data = await _sb
          .from('cart_items')
          .select('*, products(*, vendor_profiles(shop_name), categories(name))')
          .eq('user_id', currentUserId);
      return (data as List).map((m) => CartItem.fromMap(m)).toList();
    } catch (e) {
      debugPrint('fetchCart error: $e');
      return [];
    }
  }

  static Future<int> getCartCount() async {
    try {
      final data = await _sb
          .from('cart_items')
          .select('id')
          .eq('user_id', currentUserId);
      return (data as List).length;
    } catch (e) {
      return 0;
    }
  }

  static Future<void> addToCart(String productId, {int quantity = 1, bool forceReplace = false}) async {
    final currentCart = await fetchCart();
    if (currentCart.isNotEmpty) {
      final existingVendorId = currentCart.first.product?.vendorId;
      final existingShopName = currentCart.first.product?.vendorShopName ?? 'Current Shop';
      if (existingVendorId != null) {
        final newProduct = await fetchProduct(productId);
        if (newProduct != null && newProduct.vendorId != existingVendorId) {
          if (!forceReplace) {
            throw CartVendorMismatchException(
              existingShopName: existingShopName,
              newShopName: newProduct.vendorShopName ?? 'New Shop',
            );
          } else {
            await clearCart();
          }
        }
      }
    }

    await _sb.from('cart_items').upsert({
      'user_id': currentUserId,
      'product_id': productId,
      'quantity': quantity,
    }, onConflict: 'user_id,product_id');
  }

  static Future<void> updateCartQuantity(String cartItemId, int quantity) async {
    if (quantity <= 0) {
      await _sb.from('cart_items').delete().eq('id', cartItemId);
    } else {
      await _sb
          .from('cart_items')
          .update({'quantity': quantity}).eq('id', cartItemId);
    }
  }

  static Future<void> removeFromCart(String cartItemId) async {
    await _sb.from('cart_items').delete().eq('id', cartItemId);
  }

  static Future<void> clearCart() async {
    await _sb.from('cart_items').delete().eq('user_id', currentUserId);
  }

  // ── Orders ─────────────────────────────────────────────────────────────────
  static Future<Order?> placeOrder({
    required String vendorId,
    required List<CartItem> items,
    required String deliveryAddress,
    double deliveryFee = 50,
    String? notes,
    String paymentMethod = 'COD',
  }) async {
    try {
      final double totalAmount = items.fold(0.0, (s, i) => s + i.subtotal) + deliveryFee;

      // 1. Create the order
      final orderData = await _sb.from('orders').insert({
        'customer_id': currentUserId,
        'vendor_id': vendorId,
        'total_amount': totalAmount,
        'delivery_address': deliveryAddress,
        'delivery_fee': deliveryFee,
        'customer_notes': notes,
        'payment_method': paymentMethod,
        'status': 'pending',
      }).select().single();

      final orderId = orderData['id'] as String;

      final orderItemsData = items.map((ci) => {
            'order_id': orderId,
            'product_id': ci.productId,
            'quantity': ci.quantity,
            'unit_price': ci.product?.price ?? 0,
            'product_name': ci.product?.name ?? '',
            'product_image': ci.product?.primaryImage,
          }).toList();
      final insertedItems = await _sb.from('order_items').insert(orderItemsData).select();

      // 3. Decrement stock for each product using atomic RPC
      for (final ci in items) {
        final success = await _sb.rpc('decrement_stock', params: {
          'p_product_id': ci.productId,
          'p_quantity': ci.quantity,
        });
        if (success != true) {
          throw Exception('Insufficient stock for item: ${ci.product?.name}');
        }
      }

      // 4 & 5. Clear cart and notify vendor concurrently
      await Future.wait([
        clearCart(),
        _sb.from('notifications').insert({
          'user_id': vendorId,
          'title': '🛒 New Order!',
          'body': 'You have a new order of ${items.length} item(s).',
          'type': 'new_order',
          'data': {'order_id': orderId},
        }),
      ]);

      return Order.fromMap({...orderData, 'order_items': insertedItems});
    } catch (e, st) {
      debugPrint('placeOrder error: $e\n$st');
      throw Exception('$e\n$st');
    }
  }

  /// Simplified checkout: fetches cart, picks first vendor, places order.
  /// Used by the new CartScreen which delegates address & payment selection here.
  static Future<void> placeOrderFromCart({
    required String paymentMethod,
    required String deliveryAddress,
    double deliveryFee = 199,
    String? notes,
  }) async {
    final cartItems = await fetchCart();
    if (cartItems.isEmpty) return;
    // Group by vendor and place one order per vendor
    final vendorIds = cartItems.map((i) => i.product?.vendorId ?? '').toSet();
    for (final vid in vendorIds) {
      if (vid.isEmpty) continue;
      final vendorItems = cartItems
          .where((i) => (i.product?.vendorId ?? '') == vid)
          .toList();
      await placeOrder(
        vendorId: vid,
        items: vendorItems,
        deliveryAddress: deliveryAddress,
        deliveryFee: deliveryFee,
        notes: notes,
        paymentMethod: paymentMethod,
      );
    }
  }


  /// Fetch orders for the logged-in CUSTOMER
  static Future<List<Order>> fetchCustomerOrders() async {
    try {
      final data = await _sb.from('orders').select(
            'id, customer_id, vendor_id, status, total_amount, delivery_address, delivery_fee, customer_notes, rider_id, created_at, payment_method, order_items(*), customer:user_profiles!orders_customer_id_fkey(full_name, phone), vendor:vendor_profiles!orders_vendor_id_fkey(shop_name, location, phone), rider:user_profiles!orders_rider_id_fkey(full_name, phone)',
          ).eq('customer_id', currentUserId).order('created_at', ascending: false);
      return (data as List).map((m) => Order.fromMap(Map<String, dynamic>.from(m))).toList();
    } catch (e) {
      debugPrint('fetchCustomerOrders error: $e');
      return [];
    }
  }

  /// Fetch orders for the logged-in VENDOR
  static Future<List<Order>> fetchVendorOrders({String? status}) async {
    try {
      var query = _sb.from('orders').select(
            'id, customer_id, vendor_id, status, total_amount, delivery_address, delivery_fee, customer_notes, rider_id, created_at, payment_method, order_items(*), customer:user_profiles!orders_customer_id_fkey(full_name, phone), vendor:vendor_profiles!orders_vendor_id_fkey(shop_name, location, phone), rider:user_profiles!orders_rider_id_fkey(full_name, phone)',
          ).eq('vendor_id', currentUserId);
      if (status != null) query = query.eq('status', status);
      final data = await query.order('created_at', ascending: false);
      return (data as List).map((m) => Order.fromMap(Map<String, dynamic>.from(m))).toList();
    } catch (e) {
      debugPrint('fetchVendorOrders error: $e');
      return [];
    }
  }

  /// Fetch orders assigned to logged-in RIDER
  static Future<List<Order>> fetchRiderOrders() async {
    try {
      final data = await _sb.from('orders').select(
            'id, customer_id, vendor_id, status, total_amount, delivery_address, delivery_fee, customer_notes, rider_id, created_at, payment_method, order_items(*), customer:user_profiles!orders_customer_id_fkey(full_name, phone, address), vendor:vendor_profiles!orders_vendor_id_fkey(shop_name, location, phone), rider:user_profiles!orders_rider_id_fkey(full_name, phone)',
          ).eq('rider_id', currentUserId).order('created_at', ascending: false);
      return (data as List).map((m) => Order.fromMap(Map<String, dynamic>.from(m))).toList();
    } catch (e) {
      debugPrint('fetchRiderOrders error: $e');
      return [];
    }
  }

  static Future<void> updateOrderStatus(String orderId, String status) async {
    await _sb.from('orders').update({
      'status': status,
      'updated_at': DateTime.now().toIso8601String(),
    }).eq('id', orderId);

    // If order is marked as ready, automatically notify all registered riders
    if (status == 'ready') {
      try {
        final riders = await fetchRiders();
        final notifs = riders.map((r) => {
          'user_id': r.id,
          'title': '📦 New Delivery Available!',
          'body': 'An order is ready for pickup. Accept it now!',
          'type': 'delivery_available',
          'data': {'order_id': orderId},
        }).toList();
        if (notifs.isNotEmpty) {
          await _sb.from('notifications').insert(notifs);
        }
      } catch (e) {
        debugPrint('[Notification] Error notifying riders of ready order: $e');
      }
    }
  }

  /// Fetch all unassigned orders that are ready for delivery (status = 'ready' and rider_id is null)
  static Future<List<Order>> fetchAvailableOrders() async {
    try {
      final data = await _sb.from('orders').select(
            'id, customer_id, vendor_id, status, total_amount, delivery_address, delivery_fee, customer_notes, rider_id, created_at, payment_method, order_items(*), customer:user_profiles!orders_customer_id_fkey(full_name, phone, address), vendor:vendor_profiles!orders_vendor_id_fkey(shop_name, location, phone)',
          )
          .eq('status', 'ready')
          .isFilter('rider_id', null)
          .order('created_at', ascending: false);
      return (data as List).map((m) => Order.fromMap(Map<String, dynamic>.from(m))).toList();
    } catch (e) {
      debugPrint('fetchAvailableOrders error: $e');
      return [];
    }
  }

  /// Let a rider accept/claim an available ready order atomically.
  /// Protects against race conditions if multiple riders tap simultaneously.
  static Future<void> claimOrder(String orderId) async {
    final updated = await _sb
        .from('orders')
        .update({
          'rider_id': currentUserId,
          'status': 'dispatched',
          'updated_at': DateTime.now().toIso8601String(),
        })
        .eq('id', orderId)
        .isFilter('rider_id', null)
        .eq('status', 'ready')
        .select();

    if (updated.isEmpty) {
      throw Exception('This order was just claimed by another rider.');
    }

    try {
      final order = await _sb.from('orders').select('customer_id, vendor_id').eq('id', orderId).single();
      final customerId = order['customer_id'] as String;
      final vendorId = order['vendor_id'] as String;

      await Future.wait([
        _sb.from('notifications').insert({
          'user_id': customerId,
          'title': '🏍️ Order Dispatched!',
          'body': 'A rider has accepted your order and is on the way.',
          'type': 'order_dispatched',
          'data': {'order_id': orderId},
        }),
        _sb.from('notifications').insert({
          'user_id': vendorId,
          'title': '🏍️ Rider Assigned!',
          'body': 'A rider has accepted and is picking up the order.',
          'type': 'rider_accepted',
          'data': {'order_id': orderId},
        }),
      ]);
    } catch (e) {
      debugPrint('claimOrder notify error: $e');
    }
  }

  static Future<void> assignRider(String orderId, String riderId) async {
    await _sb.from('orders').update({
      'rider_id': riderId,
      'status': 'dispatched',
    }).eq('id', orderId);

    // Notify the rider
    await _sb.from('notifications').insert({
      'user_id': riderId,
      'title': '🏍️ New Delivery!',
      'body': 'You have been assigned a delivery.',
      'type': 'delivery_assigned',
      'data': {'order_id': orderId},
    });
  }

  // ── Notifications ──────────────────────────────────────────────────────────
  static Future<List<AppNotification>> fetchNotifications() async {
    try {
      final data = await _sb
          .from('notifications')
          .select()
          .eq('user_id', currentUserId)
          .order('created_at', ascending: false)
          .limit(50);
      return (data as List).map((m) => AppNotification.fromMap(m)).toList();
    } catch (e) {
      return [];
    }
  }

  static Future<void> markNotificationRead(String notifId) async {
    await _sb.from('notifications').update({'is_read': true}).eq('id', notifId);
  }

  // ── Admin helpers ──────────────────────────────────────────────────────────
  static Future<List<AppUser>> fetchRiders() async {
    try {
      final data = await _sb
          .from('user_profiles')
          .select()
          .eq('role', 'rider');
      return (data as List).map((m) => AppUser.fromMap(m)).toList();
    } catch (e) {
      return [];
    }
  }

  static Future<List<Order>> fetchAllOrders() async {
    try {
      final data = await _sb.from('orders').select(
            'id, customer_id, vendor_id, status, total_amount, delivery_address, delivery_fee, customer_notes, rider_id, created_at, payment_method, order_items(*), customer:user_profiles!orders_customer_id_fkey(full_name, phone), vendor:vendor_profiles!orders_vendor_id_fkey(shop_name, location, phone), rider:user_profiles!orders_rider_id_fkey(full_name, phone)',
          ).order('created_at', ascending: false);
      return (data as List).map((m) => Order.fromMap(Map<String, dynamic>.from(m))).toList();
    } catch (e) {
      debugPrint('fetchAllOrders error: $e');
      return [];
    }
  }

  static Future<bool> isUserApproved() async {
    try {
      final user = _sb.auth.currentUser;
      if (user == null) return false;
      final data = await _sb
          .from('user_profiles')
          .select('is_approved')
          .eq('id', user.id)
          .maybeSingle();
      if (data == null) return false;
      return data['is_approved'] as bool? ?? false;
    } catch (e) {
      debugPrint('isUserApproved error: $e');
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> fetchPendingApprovals() async {
    try {
      final data = await _sb.rpc('get_pending_approvals');
      return List<Map<String, dynamic>>.from(data as List);
    } catch (e) {
      debugPrint('fetchPendingApprovals error: $e');
      return [];
    }
  }

  static Future<void> approveUser(String id, String role) async {
    try {
      await _sb.rpc('approve_user', params: {
        'p_user_id': id,
        'p_role': role,
      });
    } catch (e) {
      debugPrint('approveUser error: $e');
      rethrow;
    }
  }

  static Future<void> rejectUser(String id) async {
    try {
      await _sb.rpc('reject_user', params: {
        'p_user_id': id,
      });
    } catch (e) {
      debugPrint('rejectUser error: $e');
      rethrow;
    }
  }

  // ── Realtime ───────────────────────────────────────────────────────────────
  /// Stream of vendor's live orders (for vendor bell icon)
  static RealtimeChannel vendorOrdersStream(void Function(dynamic) onInsert) {
    return _sb
        .channel('vendor_orders')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'orders',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: currentUserId,
          ),
          callback: (payload) => onInsert(payload),
        )
        .subscribe();
  }
}
