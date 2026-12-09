import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:asset_sync_server/portfolio_analysis.dart';

void main() {
  test('full report requires six sections with validated citations', () async {
    final service = PortfolioAnalysisService({
      'ASSET_AI_ENDPOINT': 'https://model.example/chat/completions',
      'ASSET_AI_MODEL': 'test',
    }, read: (uri, {body, token}) async {
      final input = jsonDecode(body!['messages'][1]['content']);
      expect(input['report']['goal']['purpose'], 'growth');
      return {
        'choices': [
          {
            'message': {
              'content': jsonEncode({
                'sections': [
                  for (final id in [
                    'summary',
                    'performance',
                    'holdings',
                    'market',
                    'actions',
                    'watch'
                  ])
                    {
                      'id': id,
                      'items': [
                        {
                          'text': '按照用户目标评估资金安排。',
                          'refs': ['G1']
                        },
                        {
                          'text': '持仓事实还需核对。',
                          'refs': ['cash']
                        },
                        {
                          'text': '没有来源的预测。',
                          'refs': ['unknown']
                        },
                      ]
                    }
                ],
              })
            }
          }
        ]
      };
    });
    final response = await service.handle(
        Request('POST', Uri.parse('http://localhost/api/portfolio-analysis'),
            body: jsonEncode({
              'codes': [],
              'metrics': [
                {'id': 'cash', 'weight': 100}
              ],
              'limited': false,
              'report': {
                'periodMonths': 3,
                'scope': 'portfolio',
                'goal': {
                  'purpose': 'growth',
                  'years': 3,
                  'cashNeed': 0,
                  'loss': 20
                },
                'facts': [
                  {'id': 'G1', 'label': '投资目标', 'value': '长期增值'}
                ],
              },
            })));
    expect(response.statusCode, 200);
    final data = jsonDecode(await response.readAsString());
    expect(data['sections'], hasLength(6));
    for (final s in data['sections']) {
      expect(s['items'], hasLength(2));
    }
  });
  test(
      'status reports configuration without contacting external services or exposing secrets',
      () async {
    final service = PortfolioAnalysisService({
      'ASSET_AI_ENDPOINT': 'https://model.example/v1/chat/completions',
      'ASSET_AI_MODEL': 'test-model',
      'ASSET_AI_KEY': 'secret-key',
    },
        read: (uri, {body, token}) async =>
            throw StateError('unexpected request'));
    final response = service.status(Request(
        'GET', Uri.parse('http://localhost/api/portfolio-analysis/status')));
    final raw = await response.readAsString();
    expect(jsonDecode(raw)['configured'], isTrue);
    expect(raw, contains('test-model'));
    expect(raw, isNot(contains('secret-key')));
    expect(raw, isNot(contains('https://model.example')));
    expect(PortfolioAnalysisService({}).configuration['configured'], isFalse);
  });
  final now = DateTime.utc(2026, 12, 2, 12);
  const tag = 'stock:600519';
  final news = {
    'title': '年度报告',
    'url': 'https://example.org/news',
    'tags': [tag],
    'date_published': '2026-12-01T08:00:00Z',
  };
  test('indirect news requires a relevant tag and a dated disclosure', () {
    final fundNews = {
      ...news,
      '_exposure': {
        'fund': 'fund:000001',
        'subject': tag,
        'kind': 'disclosed_holding',
        'as_of': '2026-09-30',
        'url': 'https://example.org/disclosure'
      }
    };
    final items = [
      news,
      fundNews,
      {...news, 'date_published': '2025-01-01'},
      {
        ...fundNews,
        'tags': ['stock:000001']
      },
      {...news, 'date_published': '2027-01-01'}
    ];
    final result = matchFeed({'items': items}, {'fund:000001'}, now);
    expect(result, hasLength(1));
    expect(result.single['relation'], contains('2026-09-30'));
    expect(result.single['disclosure'], endsWith('/disclosure'));
  });

  test(
      'endpoint limits citations and drops invented metrics and unapproved actions',
      () async {
    final service = PortfolioAnalysisService({
      'ASSET_AI_ENDPOINT': 'https://model.example/chat/completions',
      'ASSET_AI_MODEL': 'test',
      'ASSET_AI_NEWS_FEED': 'https://feed.example/news',
    },
        clock: () => now,
        read: (uri, {body, token}) async {
          if (uri.host == 'feed.example')
            return {
              'items': [news, news]
            };
          if (uri.host == 'np-anotice-stock.eastmoney.com')
            return {
              'success': 1,
              'data': {'list': []}
            };
          if (uri.host == 'proxy.finance.qq.com')
            return {
              'code': 0,
              'data': {
                'stock': [
                  ['sh', '600519', '贵州茅台', '', 'GP-A']
                ]
              }
            };
          if (uri.host == 'search-api-web.eastmoney.com')
            return {
              'code': 0,
              'result': {
                'cmsArticleWebOld': [
                  {
                    'title': '其他公司新闻',
                    'url': 'https://finance.eastmoney.com/a/other',
                    'date': '2026-12-02 08:00:00'
                  },
                  {
                    'title': '贵州茅台发布公告',
                    'url': 'http://finance.eastmoney.com/a/test',
                    'date': '2026-12-02 08:00:00'
                  }
                ]
              }
            };
          final input = jsonDecode(body!['messages'][1]['content']);
          expect(input['options'], isNot(contains('rebalance')));
          expect(jsonEncode(input), isNot(contains('secret note')));
          expect(input['news'], hasLength(2));
          return {
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'insights': [
                      {'ref': 'N99', 'text': '不存在的来源', 'option': 'observe'},
                      {'ref': 'cash', 'text': '仓位超过99%', 'option': 'observe'},
                      {'ref': 'cash', 'text': '减仓', 'option': 'rebalance'},
                      {'ref': 'N1', 'text': '可先核对公告涉及的业务。', 'option': 'verify'},
                    ]
                  })
                }
              }
            ]
          };
        });
    final response = await service.handle(
        Request('POST', Uri.parse('http://localhost/api/portfolio-analysis'),
            body: jsonEncode({
              'metrics': [
                {'id': 'cash', 'weight': 100, 'note': 'secret note'}
              ],
              'limited': false,
              'codes': [tag],
              'account': 'secret note'
            })));
    expect(response.statusCode, 200);
    final report = jsonDecode(await response.readAsString());
    expect(report['insights'], hasLength(1));
    expect(report['news'], hasLength(2));
    expect(report['news'][0]['url'], startsWith('https://'));
  });

  test('missing model yields actionable failure without fetching anything',
      () async {
    final response = await PortfolioAnalysisService({})
        .handle(Request('POST', Uri.parse('http://localhost/')));
    expect(response.statusCode, 503);
    expect(
        () => parseSnapshot({
              'metrics': [
                {'id': 'cash', 'weight': -1}
              ],
              'codes': [],
              'limited': false
            }),
        throwsFormatException);
  });

  test('null news and announcement lists are treated as empty without warnings',
      () async {
    final service = PortfolioAnalysisService(
      {},
      clock: () => now,
      read: (uri, {body, token}) async {
        if (uri.host == 'np-anotice-stock.eastmoney.com') {
          return {'success': 1, 'data': {'list': null}};
        }
        if (uri.host == 'proxy.finance.qq.com') {
          return {'code': 0, 'data': {'stock': null}};
        }
        throw StateError('unexpected uri: $uri');
      },
    );
    final result = await service.collectNews({
      'codes': ['stock:600519'],
      'metrics': [
        {'id': 'equity', 'weight': 100}
      ],
      'limited': false,
    });
    expect(result['news'], isEmpty);
    expect(result['newsStatus'], '');
  });
}
