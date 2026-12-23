import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/error.dart';
import '../../domain/bigloop/market_assessment.dart';
import '../../domain/bigloop/market_evidence.dart';

class MarketModelConnection {
  MarketModelConnection(String address, String name, String key)
    : endpoint = Uri.parse(address.trim()),
      model = name.trim(),
      apiKey = key.trim() {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.pathSegments.where((s) => s.isNotEmpty).isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.authority.contains('@') ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        model.isEmpty ||
        model.length > 160 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(model + apiKey)) {
      throw const FormatException('HTTPS 요청 주소와 모델 이름을 확인하세요.');
    }
  }
  final Uri endpoint;
  final String model, apiKey;
  String get identity => marketDigest([endpoint.toString(), model]);
}

class MarketModelSettings {
  MarketModelSettings(this.storage);
  final FlutterSecureStorage storage;
  static const _key = 'macro_model_connection_v1';

  Future<MarketModelConnection?> load() async {
    final raw = await storage.read(key: _key);
    if (raw == null) return null;
    final row = jsonDecode(raw) as Map;
    return MarketModelConnection(row['endpoint'], row['model'], row['token']);
  }

  Future<void> save(MarketModelConnection c) => storage.write(
    key: _key,
    value: jsonEncode({
      'endpoint': c.endpoint.toString(),
      'model': c.model,
      'token': c.apiKey,
    }),
  );
  Future<void> clear() => storage.delete(key: _key);
}

const marketModelInstructions = '''
당신은 미국 ETF 포트폴리오의 시장 분석가다. 제공된 관측값과 전략 원칙만 사용한다.
최근 완결 일봉 수익률·연환산 로그 변동성·추세 효율(0~1)·고점 대비 낙폭과 거시 자료를 함께 읽는다.
같은 종목을 사용하는 전략의 합산 집중, 폭넓은 추세인지, 횡보·추세 반전 위험, 레버리지와 회전 비용을 검토한다.
금리(ratePercent)는 % 단위다. 비용과 수익률은 소수 비율이다. 전략별 feeEvidenceId의 편도 수수료, 매도 부담금과 왕복 손익분기 상승률을 비교한다. 회전이 잦으면 비용 부담이 커진다. 관측하지 않은 스프레드나 슬리피지, 미래 순수익을 추정하지 않는다. 기초 종목 간 일간 수익률 상관도 점검한다.
예측 확률이나 검증되지 않은 우위를 꾸며내지 않는다. 근거가 엇갈리거나 부족하면 abstain을 선택한다.
riskScale은 사용자가 허용한 위험의 사용 비율이다. scores는 기존 위험예산에 곱하는 상대적 선호도다.
registeredRiskModels에 없는 후보는 연구용이다. 실제 운용 여부는 앱에서 재검사한다.
모든 scores가 0이거나 riskScale이 0인 allocate는 위험 전략 배분을 전부 0으로 제안한다.
다른 키 없이 JSON 객체 하나만 출력한다.
{"action":"allocate 또는 abstain","evidenceHash":"입력과 동일","riskScale":0.0,"scores":{"등록된 각 전략 ID":0.0},"evidenceIds":["실제 근거 ID"],"thesis":"근거를 연결한 짧은 한국어 설명","invalidation":"어떤 변화에서 이 판단을 다시 볼지 한국어로"}
allocate는 전략마다 0~1 점수를 주고 가격과 거시 자료를 각각 하나 이상 인용한다.
abstain은 riskScale=0, scores={}와 판단을 유보한 근거 ID를 반환한다. 종목 매수·매도 주문을 만들지 않는다.
''';

class MarketModelClient {
  MarketModelClient(this.dio);
  final Dio dio;

  Future<MarketAssessment> analyze(
    MarketModelConnection config,
    MarketEvidence evidence,
  ) async {
    try {
      final response = await dio.postUri<String>(
        config.endpoint,
        data: {
          'model': config.model,
          'stream': false,
          'response_format': {'type': 'json_object'},
          'messages': [
            {'role': 'system', 'content': marketModelInstructions},
            {
              'role': 'user',
              'content': jsonEncode({
                'evidenceHash': evidence.hash,
                ...evidence.toJson(),
              }),
            },
          ],
        },
        options: Options(
          headers: {
            if (config.apiKey.isNotEmpty)
              'Authorization': 'Bearer ${config.apiKey}',
          },
          contentType: Headers.jsonContentType,
          responseType: ResponseType.plain,
          followRedirects: false,
          maxRedirects: 0,
          validateStatus: (code) => code == 200,
          sendTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 90),
        ),
      );
      final raw = response.data;
      if (raw == null || raw.length > 131072) {
        throw const FormatException('AI 응답 크기 오류');
      }
      final row = jsonDecode(raw);
      if (row is! Map ||
          row['model'] is! String ||
          (row['model'] as String).trim().isEmpty ||
          (row['model'] as String).length > 160 ||
          row['choices'] is! List ||
          row['choices'].length != 1) {
        throw const FormatException('AI 모델 또는 응답 형식을 확인하세요.');
      }
      final choice = row['choices'][0];
      if (choice is! Map ||
          choice['finish_reason'] != 'stop' ||
          choice['message'] is! Map ||
          choice['message']['refusal'] != null ||
          choice['message']['content'] is! String) {
        throw const FormatException('AI가 분석을 완료하지 못했습니다.');
      }
      return MarketAssessment.parse(
        evidence: evidence,
        model: row['model'],
        connection: config.identity,
        requestedModel: config.model,
        instructionHash: marketDigest(marketModelInstructions),
        body: jsonDecode(choice['message']['content'] as String),
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      throw BusinessError(switch (code) {
        401 || 403 => 'AI 서비스 인증이 거절되었습니다. 연결 설정을 확인하세요.',
        429 => 'AI 서비스 사용 한도에 도달했습니다. 잠시 후 다시 분석하세요.',
        _ => 'AI 서비스 응답을 받지 못했습니다. 주소와 연결 상태를 확인하세요.',
      });
    } on FormatException catch (e) {
      // JSON parser exceptions can contain excerpts from the provider response.
      if (e.source != null) {
        throw const BusinessError('AI 서비스가 유효한 JSON을 반환하지 않았습니다.');
      }
      throw BusinessError(e.message);
    }
  }
}
