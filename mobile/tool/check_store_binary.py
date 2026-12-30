"""Fails when an App Store build still contains payments outside In-App Purchase, or the UZARO balance (App Review 2.5.19).

usage: python check_store_binary.py <Runner.app | libapp.so>
"""
import sys
from pathlib import Path

# Must be present: proves the Dart strings are readable, so a clean result means something.
CONTROL = '/v1/usernames/me'

FORBIDDEN = [
    # Payme and card transfers with a receipt
    '/v1/wallet/payme', '/v1/wallet/topups', 'checkout_url', 'payme.png', 'topup_payme', 'https://payme.uz', 'https://click.uz',
    'card_holder', 'topup_step1', 'wallet_method_card', 'Payme orqali', 'через Payme', 'with Payme',
    # paid ads and shops by card
    'ad_pay_by_card', 'ad_upload_receipt', 'shop_pay_title', 'admin_receipt', 'api_RECEIPT_REQUIRED',
    # Telegram card invoices, Stars and Premium sold outside the App Store
    'payment_card_confirm', 'payment_card_unsupported', 'stars_buy_fragment', 'fragment.com/stars', 'premium_bot_username',
    # the UZARO balance and what it buys; drop this group when uzaroBalanceCompiled (store_rules.dart) is on again
    '/v1/wallet', '/v1/gifts/catalog', '/v1/gifts/send', '/v1/badges/buy', '/v1/frames/buy', '/v1/usernames/buy', '/v1/ads/mine', 'pay-wallet',
    'gifts_topup', 'gifts_balance', 'gifts_buy', 'welcome_bonus_title', 'api_INSUFFICIENT_BALANCE', 'ad_pay_wallet', 'uzaro_username_short_hint',
    'UZARO balansi', 'баланса UZARO', 'UZARO balance',
]

# TDLib's own list of server options (OptionManager.cpp) has this name in every build; in the app's code it still fails.
TDLIB_OWN = 'premium_bot_username'


def contains(data: bytes, text: str) -> bool:
    """Dart keeps strings as Latin-1, or as UTF-16 when a character does not fit; assets are UTF-8."""
    return any(text.encode(encoding) in data for encoding in ('utf-8', 'utf-16-le'))


def check(blobs: dict[str, bytes]) -> list[str]:
    problems = [
        f'{name}: {text}'
        for name, data in blobs.items()
        for text in FORBIDDEN
        if (text in name or contains(data, text)) and not (text == TDLIB_OWN and Path(name).name in ('tdjson', 'libtdjson.so'))
    ]
    if not any(contains(data, CONTROL) for data in blobs.values()):
        problems.append(f'control string {CONTROL} not found: this is not the app binary, nothing was checked')
    return problems


def self_check() -> None:
    clean = {'App': CONTROL.encode()}
    assert check(clean) == []
    assert check({**clean, 'a': b'x/v1/wallet/payme'})
    assert check({**clean, 'a': 'Оплатить через Payme'.encode('utf-16-le')})
    assert check({**clean, 'a': 'Пополнить баланс UZARO, с баланса UZARO'.encode('utf-16-le')})
    assert check({**clean, 'assets/payme.png': b''})
    assert check({**clean, 'tdjson.framework/tdjson': TDLIB_OWN.encode()}) == []
    assert check({**clean, 'tdjson.framework/tdjson': b'checkout_url'})
    assert check({**clean, 'App.framework/App': TDLIB_OWN.encode()})
    assert check({'App': b'nothing readable'})


def main() -> int:
    self_check()
    target = Path(sys.argv[1])
    files = [target] if target.is_file() else [p for p in target.rglob('*') if p.is_file()]
    problems = check({str(p): p.read_bytes() for p in files})
    for problem in problems:
        print(f'::error::Payment or balance code in the App Store build: {problem}')
    if not problems:
        print(f'OK: {len(files)} file(s), no payments outside In-App Purchase, no UZARO balance')
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
