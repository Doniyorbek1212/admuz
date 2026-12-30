# App Store resubmission texts (Guideline 2.5.19)

Written for version 1.1.25, build 28: the App Store build without the UZARO balance (`uzaroBalanceCompiled` in
`mobile/lib/core/store_rules.dart`). The texts are not true for builds 24 to 27. Send the reply only after build 28 is selected.

## App description

Remove the section "UZARO BALANCE (OPTIONAL IN-APP PURCHASES)". Build 28 sells nothing.

## App Review notes

```
PAYMENTS IN THIS APP - RESPONSE TO GUIDELINE 2.5.19 (version 1.1.25, build 28)

1. Build 28 does not sell anything and collects no payments. There are no in-app purchases in this version.

2. We removed the following from the iOS binary, not only from the screens:
- the paid gift credits (the UZARO balance): top-up, wallet and gift shop
- everything the balance could buy: the paid badge, profile frames, short @names and Hub ads
- the Payme integration and card transfers with a receipt
- card payment of Telegram bot invoices
- links to buy Telegram Stars or Premium outside the App Store
This code is excluded at compile time, and our release build fails if it is found in the binary.

3. Gifts, a badge or a frame that a user already has are still shown. A user who already has a badge or a frame can change it or take it off for free. Nothing can be bought.

4. The names "Payme" and "Click" still appear in the app's anti-phishing filter. It warns users about scam links that imitate Uzbek payment services. It takes no payments.

5. UZARO is a Telegram client built on TDLib, Telegram's open-source library. TDLib contains type definitions and option names for the whole Telegram API, including payments. The app does not submit card payments through it. Bot invoices can be paid only with Telegram Stars the user already has.

6. Shops in the app sell physical goods. The buyer pays the seller directly on receipt; the app does not process these payments.
```

## Reply to the App Review message

```
Hello,

Thank you for the details. In build 28 we removed the card payment collection, the local payment-provider integration and the paid gift credits from the iOS app at compile time, so the code is no longer in the binary. Card payment of Telegram bot invoices and links to purchases outside the App Store were removed as well.

This version sells nothing and has no in-app purchases. The details are in the App Review notes.

Please let us know if you find anything else.
```

## Bringing In-App Purchase back

1. The owner updates the legal entity details, signs the Paid Apps Agreement and adds the bank and tax details. On 2026-12-30 its status was "New". The Apple account is in a person's name, while the operator of UZARO is a company: decide first who receives the money.
2. Set `uzaroBalanceCompiled` to true and drop the balance group from `FORBIDDEN` in `mobile/tool/check_store_binary.py`.
3. Upload a review screenshot to each of the eight `uzaro_topup_*` products (still drafts) and submit them with the version.
4. Keep `store_test_purchases` on in the production server for the review: App Review buys in the sandbox. Turn it off after approval.
5. Buy one pack in TestFlight and check that the balance is credited.
6. Describe the balance and its In-App Purchases in the app description and in the notes.
