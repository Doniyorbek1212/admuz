# App Store resubmission texts (Guideline 2.5.19)

Use only with a build made by `ios-release.yml` after `STORE=appstore` was added; the texts are not true for build 24.
Replace `<BUILD>` with the new build number.

## Added to the app description

```
UZARO BALANCE (OPTIONAL IN-APP PURCHASES)
• Top up your UZARO balance with In-App Purchase
• Spend it on animated gifts, profile frames, the UZARO badge, short @names and ads in the Hub
• Purchased balance does not expire
• Messaging and calls work without any purchase
```

## App Review notes

```
Payments in this app

1. The only way to buy the UZARO balance in the iOS app is In-App Purchase (consumables uzaro_topup_5000 to uzaro_topup_12000000). The balance is shown in Uzbek so'm and pays for digital items inside UZARO: animated gifts, profile frames, the UZARO badge, short @names and ads in the Hub.
   Where to find it: My profile > Wallet > Top up.

2. In response to the Guideline 2.5.19 message we removed the following from the iOS binary, not only from the screens: the Payme integration, card transfers with a receipt, card payment of Telegram bot invoices, and links to buy Telegram Stars or Premium outside the App Store. This code is excluded at compile time, and our release build fails if it is found in the binary.

3. The names "Payme" and "Click" still appear in the app's anti-phishing filter. It warns users about scam links that imitate Uzbek payment services. It takes no payments.

4. UZARO is a Telegram client built on TDLib, Telegram's open-source library. TDLib contains type definitions for the whole Telegram API, including payment types. The app does not submit card payments through it. Bot invoices can be paid only with Telegram Stars the user already has.

5. Shops in the app sell physical goods. The buyer pays the seller directly on receipt; the app does not process these payments.
```

## Reply to the App Review message

```
Hello,

Thank you for the details. We removed the card payment collection and the local payment-provider integration from the iOS app at compile time, so the code is no longer in the binary of build <BUILD>. Card payment of Telegram bot invoices and links to purchases outside the App Store were removed as well.

The paid gift credits are the UZARO balance. On iOS it is sold only through In-App Purchase. We submitted these products with this version and described them in the app description and in the App Review notes.

Please let us know if you find anything else.
```

## Before submitting

1. In App Store Connect, complete the eight `uzaro_topup_*` products (on 2026-12-28 all were "Prepare for Submission") and submit them with the version.
2. Check that the Paid Apps Agreement is active.
3. Set `store_test_purchases` on in the production server for the review. App Review buys in the sandbox, and the server refuses sandbox purchases with `TEST_PURCHASE` while it is off. Turn it off after approval.
4. Buy one pack in TestFlight and check that the balance is credited.
5. Check the wallet path in the notes against the new build.
