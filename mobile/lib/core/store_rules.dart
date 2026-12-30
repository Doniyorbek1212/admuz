import 'dart:io';

/// False in the App Store build (`--dart-define=STORE=appstore`). A compile-time constant, so everything behind it
/// (Payme, card transfers and receipts, card invoices, links to outside sellers) is left out of the binary, not just
/// hidden: App Review 2.5.19 looks at the code. Put this constant itself in the condition at each place that leads
/// to such code; `tool/check_store_binary.py` fails the iOS release when something slips through.
const externalPaymentsCompiled = _store != 'appstore';

/// False in the App Store build until the Paid Apps Agreement is active: the UZARO balance and everything it buys
/// (top-up, the gift shop, new badges, frames and short names, paid ads) is left out of that binary, because App
/// Review 2.5.19 also named the paid gift credits. Set to true to bring In-App Purchase back. Like
/// [externalPaymentsCompiled], put the constant itself in the condition.
const uzaroBalanceCompiled = _store != 'appstore';

/// App Store Review Guideline 3.1.1: on iOS, digital goods and services (Telegram Premium and Stars, paid hub
/// ads, paid shop slots) may be sold only through Apple's In-App Purchase, and the app may not point users to
/// other ways of paying. Until those go through IAP, the iOS build hides the purchase flows; everything that is
/// free or already paid keeps working. `--dart-define=STORE_PAYMENTS=on` lifts this for an ad-hoc test build.
///
/// Google Play's payments policy is the same for digital goods (Play Billing only), so the Play build
/// (`--dart-define=STORE=play`) hides them too. The APK from the website keeps card-transfer payments.
bool get storeBlocksExternalPayments =>
    !externalPaymentsCompiled ||
    ((Platform.isIOS || _store == 'play') && const String.fromEnvironment('STORE_PAYMENTS') != 'on');

/// Store builds top the UZARO balance up through the store's own billing (Google Play Billing, App Store In-App
/// Purchase) instead of Payme or a card transfer.
bool get storeBillingTopUp => (uzaroBalanceCompiled && Platform.isIOS) || (Platform.isAndroid && _store == 'play');

/// Spending the balance on digital goods (gifts, the badge, names): blocked only where the balance cannot be bought
/// through the store itself.
bool get storeBlocksWalletSpending => !uzaroBalanceCompiled || (storeBlocksExternalPayments && !storeBillingTopUp);

/// The Play build also offers the card transfer with a receipt an admin approves, under the Play Billing packs
/// (the owner's choice, against Play's payments policy for digital goods). iOS keeps In-App Purchase only.
bool get storeOffersCardReceipt => Platform.isAndroid && _store == 'play';

/// App Review rejected 1.1.24 (guideline 2.5.19) for card payments outside In-App Purchase: Telegram bot
/// invoices paid with a saved card or the provider's web form. iOS pays bot invoices with Stars only.
bool get storeBlocksCardInvoices => !externalPaymentsCompiled || Platform.isIOS;

const _store = String.fromEnvironment('STORE');
