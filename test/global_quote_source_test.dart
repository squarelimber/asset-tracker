import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:asset_tracker/services/market/global_quote_source.dart';

GlobalQuoteSource _sourceWith(String body) {
  final client = MockClient((req) async => http.Response.bytes(
        latin1.encode(body),
        200,
      ));
  return GlobalQuoteSource(client: client);
}

void main() {
  test('parses A-share index quotes', () async {
    final source = _sourceWith('var hq_str_sh000001="SH,3800.0,3890.0,3896.0,3940.0,3885.0";');
    final quotes = await source.fetch();
    final sh = quotes.firstWhere((q) => q.code == 'sh000001');
    expect(sh.isSuccess, isTrue);
    expect(sh.price, 3896.0);
    expect(sh.change, closeTo(6.0, 1e-9));
    expect(sh.changePct, closeTo(6 / 3890, 1e-9));
  });

  test('parses HSI quotes (rt_hk prefix)', () async {
    final source = _sourceWith(
        'var hq_str_rt_hkHSI="HSI,HSI,25526.650,25530.279,25669.520,25393.130,25668.031,1";');
    final quotes = await source.fetch();
    final hsi = quotes.firstWhere((q) => q.code == 'rt_hkHSI');
    expect(hsi.price, 25668.031);
    expect(hsi.change, closeTo(25668.031 - 25530.279, 1e-9));
  });

  test('parses US index quotes (gb_ prefix)', () async {
    final source = _sourceWith(
        'var hq_str_gb_ixic="IXIC,26690.6150,1.30,2026-08-08 05:30:00,342.2628,26534.6603,26712.616";');
    final quotes = await source.fetch();
    final ix = quotes.firstWhere((q) => q.code == 'gb_ixic');
    expect(ix.price, 26690.615);
    expect(ix.change, closeTo(342.2628, 1e-9));
    expect(ix.changePct, closeTo(342.2628 / (26690.615 - 342.2628), 1e-9));
  });

  test('parses dollar sign in Dow Jones symbol alongside other quotes', () async {
    final source = _sourceWith(
      r'var hq_str_gb_$dji="DJI,43010.00,0.5,time,210.00,42800.00,42800.00";'
      'var hq_str_gb_ixic="IXIC,26690.6150,1.30,time,342.2628,26534.6603,26712.616";',
    );
    final quotes = await source.fetch();
    final dow = quotes.firstWhere((quote) => quote.code == r'gb_$dji');
    expect(dow.price, 43010);
    expect(dow.changePct, closeTo(210 / 42800, 1e-9));
    expect(quotes.any((quote) => quote.code == 'gb_ixic'), isTrue);
  });

  test('parses Nikkei (int_ prefix with change+pct fields)', () async {
    final source = _sourceWith('var hq_str_int_nikkei="N225,44946.64,-408.35,-0.90";');
    final quotes = await source.fetch();
    final nk = quotes.firstWhere((q) => q.code == 'int_nikkei');
    expect(nk.price, 44946.64);
    expect(nk.change, -408.35);
    expect(nk.changePct, closeTo(-0.009, 1e-9));
  });

  test('parses expanded Asia-Pacific indices (rt_hkHSTECH & b_ prefix)', () async {
    final source = _sourceWith(
      'var hq_str_rt_hkHSTECH="HSTECH,HSTECH,5100.0,5000.0,5200.0,5050.0,5150.0,150.0";'
      'var hq_str_b_KOSPI="KOSPI,2550.40,25.50,1.01";'
      'var hq_str_b_TWSE="TWSE,22800.00,-120.00,-0.52";'
      'var hq_str_b_SENSEX="SENSEX,79500.25,310.50,0.39";',
    );
    final quotes = await source.fetch();
    final hstech = quotes.firstWhere((q) => q.code == 'rt_hkHSTECH');
    expect(hstech.group, '亚太');
    expect(hstech.price, 5150.0);
    expect(hstech.changePct, closeTo(0.03, 1e-9));

    final kospi = quotes.firstWhere((q) => q.code == 'b_KOSPI');
    expect(kospi.group, '亚太');
    expect(kospi.price, 2550.40);
    expect(kospi.changePct, closeTo(0.0101, 1e-9));

    final twse = quotes.firstWhere((q) => q.code == 'b_TWSE');
    expect(twse.group, '亚太');
    expect(twse.change, -120.00);

    final sensex = quotes.firstWhere((q) => q.code == 'b_SENSEX');
    expect(sensex.group, '亚太');
    expect(sensex.price, 79500.25);
  });

  test('parses commodity quotes (hf_ prefix)', () async {
    final source = _sourceWith(
        'var hq_str_hf_CL="77.031,,77.080,77.110,78.770,76.530,04:59:59,77.290,78.170";');
    final quotes = await source.fetch();
    final cl = quotes.firstWhere((q) => q.code == 'hf_CL');
    expect(cl.price, 77.031);
    expect(cl.change, closeTo(77.031 - 77.290, 1e-9));
    expect(cl.unit, '美元/桶');
  });

  test('parses FX mid price (fx_ prefix)', () async {
    final source = _sourceWith(
        'var hq_str_fx_susdcny="02:52:32,6.7372000000,6.7655000000,6.7513000000,171.0,6.7483000000,6.7513000000,6.7342000000,6.7513000000";');
    final quotes = await source.fetch();
    final usd = quotes.firstWhere((q) => q.code == 'fx_susdcny');
    expect(usd.price, 6.7513);
    expect(usd.fxSymbol, 'USD');
    expect(usd.change, closeTo(6.7513 - 6.7342, 1e-9));
  });

  test('all catalog codes parse or are skipped gracefully', () async {
    final source = _sourceWith(
        'var hq_str_sh000001="SH,3800.0,3890.0,3896.0,3940.0,3885.0";');
    final quotes = await source.fetch();
    // Only the provided symbol parses; others are skipped without error.
    expect(quotes.length, 1);
  });
}
