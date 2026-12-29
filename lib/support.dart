import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:switchboard/globalHelpers.dart';

/// The monthly subscriptions, smallest first, each twice the one before: $5,
/// $10, $20 and $40. The prices themselves are set in the stores. What they give
/// is more images, see `Images.limits`.
const supportTiers = {
  "com.zontreck.switchboard.support1": "Friend",
  "com.zontreck.switchboard.support2": "Supporter",
  "com.zontreck.switchboard.support3": "Champion",
  "com.zontreck.switchboard.support4": "Cornerstone",
};

/// Whether [to] is a larger tier than [from].
bool isUpgrade(String from, String to) {
  final tiers = supportTiers.keys.toList();
  return tiers.indexOf(to) > tiers.indexOf(from);
}

/// Whether an app store hands out this copy. Stores want money to go through
/// them, and don't allow links to places like Patreon. Only
/// tools/macos-app-store.sh sets this for a Mac.
bool get isStoreEdition =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.android => true,
      TargetPlatform.macOS => const bool.fromEnvironment("MAC_APP_STORE"),
      _ => false,
    };

String get storeName => Capabilities.isApple ? "the App Store" : "Google Play";

/// Where people change or cancel what they subscribed to.
Uri manageAddress(String? tier) => Capabilities.isApple
    ? Uri.https("apps.apple.com", "/account/subscriptions")
    : Uri.https("play.google.com", "/store/account/subscriptions", {
        "package": "com.zontreck.switchboard",
        "sku": ?tier,
      });

/// A tier as the store offers it.
class SupportOffer {
  final String id;

  /// As the store writes it for this person, such as "5,00 €".
  final String price;
  const SupportOffer(this.id, this.price);

  String get name => supportTiers[id]!;
}

/// What somebody gives each month. Only the store knows of it: the Switchboard
/// server isn't told.
abstract class Support extends ChangeNotifier {
  static Support? A = isStoreEdition ? StoreSupport() : null;

  /// The tier that is paid for now.
  String? active;

  /// Why the last purchase didn't work, until the next.
  String? problem;
  bool isBuying = false;

  /// Has to run whenever the app starts: Google gives the money back if the
  /// app doesn't confirm a purchase, which can also arrive later.
  Future<void> start();

  /// Smallest first. Empty if the store can't be asked.
  Future<List<SupportOffer>> offers();

  /// Subscribes, or changes to this tier from another.
  Future<void> choose(SupportOffer offer);

  /// Asks the store again what is paid for.
  Future<void> refresh();
}

class StoreSupport extends Support {
  InAppPurchase get _store => InAppPurchase.instance;
  final _details = <String, ProductDetails>{};
  StreamSubscription<List<PurchaseDetails>>? _updates;

  /// What Google needs to change a subscription, instead of adding another.
  GooglePlayPurchaseDetails? _old;

  @override
  Future<void> start() async {
    try {
      _updates ??= _store.purchaseStream.listen(
        _updated,
        onError: (e) => debugPrint("The store had a problem: $e"),
      );
    } catch (e) {
      debugPrint("No store: $e");
      return;
    }
    await refresh();
  }

  Future<void> _updated(List<PurchaseDetails> purchases) async {
    for (final p in purchases) {
      // Waits for somebody else, such as a parent, or for a payment.
      if (p.status != PurchaseStatus.pending) {
        problem = p.status == PurchaseStatus.error
            ? p.error?.message ?? "The purchase didn't work."
            : null;
      }
      if (p.pendingCompletePurchase) await _complete(p);
    }
    isBuying = false;
    await refresh();
    notifyListeners();
  }

  Future<void> _complete(PurchaseDetails p) async {
    try {
      await _store.completePurchase(p);
    } catch (e) {
      debugPrint("Not confirmed yet, the next start tries again: $e");
    }
  }

  @override
  Future<void> refresh() async {
    try {
      final now = Capabilities.isApple ? await _apple() : await _google();
      if (now == active) return;
      active = now;
      notifyListeners();
    } catch (e) {
      debugPrint("What is subscribed to stays as it was known: $e");
    }
  }

  Future<String?> _apple() async {
    final paid = {
      for (final t in await SK2Transaction.currentEntitlements()) t.productId,
    };
    return _largest(paid);
  }

  /// There should never be more than one, but if there is, the best counts.
  static String? _largest(Iterable<String> paid) =>
      supportTiers.keys.where(paid.contains).lastOrNull;

  Future<String?> _google() async {
    if (!await _store.isAvailable()) return active;
    final result = await _store
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
        .queryPastPurchases();
    if (result.error != null) return active;
    final paid = <String, GooglePlayPurchaseDetails>{};
    for (final p in result.pastPurchases) {
      if (!supportTiers.containsKey(p.productID) ||
          p.status == PurchaseStatus.pending) {
        continue;
      }
      if (p.pendingCompletePurchase) await _complete(p);
      paid[p.productID] = p;
    }
    final largest = _largest(paid.keys);
    _old = paid[largest];
    return largest;
  }

  @override
  Future<List<SupportOffer>> offers() async {
    try {
      if (!await _store.isAvailable()) return const [];
      final found = await _store.queryProductDetails(supportTiers.keys.toSet());
      _details.clear();
      for (final p in found.productDetails) {
        // Google lists every way to pay for one; the first is the usual.
        _details.putIfAbsent(p.id, () => p);
      }
    } catch (e) {
      debugPrint("No subscriptions: $e");
      return const [];
    }
    return [
      for (final id in supportTiers.keys)
        if (_details[id] case final p?) SupportOffer(id, p.price),
    ];
  }

  @override
  Future<void> choose(SupportOffer offer) async {
    if (isBuying || offer.id == active) return;
    problem = null;
    isBuying = true;
    notifyListeners();
    try {
      final details = _details[offer.id]!;
      final old = _old;
      // The plugin's name for everything that isn't used up.
      final shown = await _store.buyNonConsumable(
        purchaseParam: Capabilities.isApple
            ? PurchaseParam(productDetails: details)
            : GooglePlayPurchaseParam(
                productDetails: details,
                changeSubscriptionParam: old == null
                    ? null
                    : ChangeSubscriptionParam(
                        oldPurchaseDetails: old,
                        replacementMode: isUpgrade(old.productID, offer.id)
                            // At once, for the difference until the renewal.
                            ? ReplacementMode.chargeProratedPrice
                            // They keep what they paid for until then.
                            : ReplacementMode.deferred,
                      ),
              ),
      );
      if (!shown) throw StateError("not shown");
    } catch (e) {
      debugPrint("$e");
      isBuying = false;
      problem = "The store can't start this purchase right now.";
      notifyListeners();
    }
  }
}
