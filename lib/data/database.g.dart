// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $AccountsTable extends Accounts
    with TableInfo<$AccountsTable, AccountRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AccountsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _uuidMeta = const VerificationMeta('uuid');
  @override
  late final GeneratedColumn<String> uuid = GeneratedColumn<String>(
    'uuid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    additionalChecks: GeneratedColumn.checkTextLength(
      minTextLength: 1,
      maxTextLength: 64,
    ),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _currencyMeta = const VerificationMeta(
    'currency',
  );
  @override
  late final GeneratedColumn<String> currency = GeneratedColumn<String>(
    'currency',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('CNY'),
  );
  static const VerificationMeta _isOperatingMeta = const VerificationMeta(
    'isOperating',
  );
  @override
  late final GeneratedColumn<bool> isOperating = GeneratedColumn<bool>(
    'is_operating',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_operating" IN (0, 1))',
    ),
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    uuid,
    name,
    type,
    currency,
    isOperating,
    note,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'accounts';
  @override
  VerificationContext validateIntegrity(
    Insertable<AccountRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('uuid')) {
      context.handle(
        _uuidMeta,
        uuid.isAcceptableOrUnknown(data['uuid']!, _uuidMeta),
      );
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('currency')) {
      context.handle(
        _currencyMeta,
        currency.isAcceptableOrUnknown(data['currency']!, _currencyMeta),
      );
    }
    if (data.containsKey('is_operating')) {
      context.handle(
        _isOperatingMeta,
        isOperating.isAcceptableOrUnknown(
          data['is_operating']!,
          _isOperatingMeta,
        ),
      );
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AccountRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AccountRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      uuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uuid'],
      ),
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      currency: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}currency'],
      )!,
      isOperating: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_operating'],
      ),
      note: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $AccountsTable createAlias(String alias) {
    return $AccountsTable(attachedDatabase, alias);
  }
}

class AccountRow extends DataClass implements Insertable<AccountRow> {
  final int id;
  final String? uuid;
  final String name;
  final String type;
  final String currency;
  final bool? isOperating;
  final String? note;
  final DateTime createdAt;
  final DateTime updatedAt;
  const AccountRow({
    required this.id,
    this.uuid,
    required this.name,
    required this.type,
    required this.currency,
    this.isOperating,
    this.note,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    if (!nullToAbsent || uuid != null) {
      map['uuid'] = Variable<String>(uuid);
    }
    map['name'] = Variable<String>(name);
    map['type'] = Variable<String>(type);
    map['currency'] = Variable<String>(currency);
    if (!nullToAbsent || isOperating != null) {
      map['is_operating'] = Variable<bool>(isOperating);
    }
    if (!nullToAbsent || note != null) {
      map['note'] = Variable<String>(note);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  AccountsCompanion toCompanion(bool nullToAbsent) {
    return AccountsCompanion(
      id: Value(id),
      uuid: uuid == null && nullToAbsent ? const Value.absent() : Value(uuid),
      name: Value(name),
      type: Value(type),
      currency: Value(currency),
      isOperating: isOperating == null && nullToAbsent
          ? const Value.absent()
          : Value(isOperating),
      note: note == null && nullToAbsent ? const Value.absent() : Value(note),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory AccountRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AccountRow(
      id: serializer.fromJson<int>(json['id']),
      uuid: serializer.fromJson<String?>(json['uuid']),
      name: serializer.fromJson<String>(json['name']),
      type: serializer.fromJson<String>(json['type']),
      currency: serializer.fromJson<String>(json['currency']),
      isOperating: serializer.fromJson<bool?>(json['isOperating']),
      note: serializer.fromJson<String?>(json['note']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'uuid': serializer.toJson<String?>(uuid),
      'name': serializer.toJson<String>(name),
      'type': serializer.toJson<String>(type),
      'currency': serializer.toJson<String>(currency),
      'isOperating': serializer.toJson<bool?>(isOperating),
      'note': serializer.toJson<String?>(note),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  AccountRow copyWith({
    int? id,
    Value<String?> uuid = const Value.absent(),
    String? name,
    String? type,
    String? currency,
    Value<bool?> isOperating = const Value.absent(),
    Value<String?> note = const Value.absent(),
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => AccountRow(
    id: id ?? this.id,
    uuid: uuid.present ? uuid.value : this.uuid,
    name: name ?? this.name,
    type: type ?? this.type,
    currency: currency ?? this.currency,
    isOperating: isOperating.present ? isOperating.value : this.isOperating,
    note: note.present ? note.value : this.note,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  AccountRow copyWithCompanion(AccountsCompanion data) {
    return AccountRow(
      id: data.id.present ? data.id.value : this.id,
      uuid: data.uuid.present ? data.uuid.value : this.uuid,
      name: data.name.present ? data.name.value : this.name,
      type: data.type.present ? data.type.value : this.type,
      currency: data.currency.present ? data.currency.value : this.currency,
      isOperating: data.isOperating.present
          ? data.isOperating.value
          : this.isOperating,
      note: data.note.present ? data.note.value : this.note,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AccountRow(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('currency: $currency, ')
          ..write('isOperating: $isOperating, ')
          ..write('note: $note, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    uuid,
    name,
    type,
    currency,
    isOperating,
    note,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AccountRow &&
          other.id == this.id &&
          other.uuid == this.uuid &&
          other.name == this.name &&
          other.type == this.type &&
          other.currency == this.currency &&
          other.isOperating == this.isOperating &&
          other.note == this.note &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class AccountsCompanion extends UpdateCompanion<AccountRow> {
  final Value<int> id;
  final Value<String?> uuid;
  final Value<String> name;
  final Value<String> type;
  final Value<String> currency;
  final Value<bool?> isOperating;
  final Value<String?> note;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  const AccountsCompanion({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    this.name = const Value.absent(),
    this.type = const Value.absent(),
    this.currency = const Value.absent(),
    this.isOperating = const Value.absent(),
    this.note = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
  });
  AccountsCompanion.insert({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    required String name,
    required String type,
    this.currency = const Value.absent(),
    this.isOperating = const Value.absent(),
    this.note = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
  }) : name = Value(name),
       type = Value(type);
  static Insertable<AccountRow> custom({
    Expression<int>? id,
    Expression<String>? uuid,
    Expression<String>? name,
    Expression<String>? type,
    Expression<String>? currency,
    Expression<bool>? isOperating,
    Expression<String>? note,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (uuid != null) 'uuid': uuid,
      if (name != null) 'name': name,
      if (type != null) 'type': type,
      if (currency != null) 'currency': currency,
      if (isOperating != null) 'is_operating': isOperating,
      if (note != null) 'note': note,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
    });
  }

  AccountsCompanion copyWith({
    Value<int>? id,
    Value<String?>? uuid,
    Value<String>? name,
    Value<String>? type,
    Value<String>? currency,
    Value<bool?>? isOperating,
    Value<String?>? note,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
  }) {
    return AccountsCompanion(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      name: name ?? this.name,
      type: type ?? this.type,
      currency: currency ?? this.currency,
      isOperating: isOperating ?? this.isOperating,
      note: note ?? this.note,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (uuid.present) {
      map['uuid'] = Variable<String>(uuid.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (currency.present) {
      map['currency'] = Variable<String>(currency.value);
    }
    if (isOperating.present) {
      map['is_operating'] = Variable<bool>(isOperating.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AccountsCompanion(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('currency: $currency, ')
          ..write('isOperating: $isOperating, ')
          ..write('note: $note, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }
}

class $InstrumentsTable extends Instruments
    with TableInfo<$InstrumentsTable, InstrumentRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $InstrumentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _uuidMeta = const VerificationMeta('uuid');
  @override
  late final GeneratedColumn<String> uuid = GeneratedColumn<String>(
    'uuid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _canonicalKeyMeta = const VerificationMeta(
    'canonicalKey',
  );
  @override
  late final GeneratedColumn<String> canonicalKey = GeneratedColumn<String>(
    'canonical_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    additionalChecks: GeneratedColumn.checkTextLength(
      minTextLength: 1,
      maxTextLength: 64,
    ),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _assetTypeMeta = const VerificationMeta(
    'assetType',
  );
  @override
  late final GeneratedColumn<String> assetType = GeneratedColumn<String>(
    'asset_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pricingModeMeta = const VerificationMeta(
    'pricingMode',
  );
  @override
  late final GeneratedColumn<String> pricingMode = GeneratedColumn<String>(
    'pricing_mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _marketSourceMeta = const VerificationMeta(
    'marketSource',
  );
  @override
  late final GeneratedColumn<String> marketSource = GeneratedColumn<String>(
    'market_source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('manual'),
  );
  static const VerificationMeta _symbolMeta = const VerificationMeta('symbol');
  @override
  late final GeneratedColumn<String> symbol = GeneratedColumn<String>(
    'symbol',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _currencyMeta = const VerificationMeta(
    'currency',
  );
  @override
  late final GeneratedColumn<String> currency = GeneratedColumn<String>(
    'currency',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('CNY'),
  );
  static const VerificationMeta _exposureCategoryMeta = const VerificationMeta(
    'exposureCategory',
  );
  @override
  late final GeneratedColumn<String> exposureCategory = GeneratedColumn<String>(
    'exposure_category',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    uuid,
    canonicalKey,
    name,
    assetType,
    pricingMode,
    marketSource,
    symbol,
    currency,
    exposureCategory,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'instruments';
  @override
  VerificationContext validateIntegrity(
    Insertable<InstrumentRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('uuid')) {
      context.handle(
        _uuidMeta,
        uuid.isAcceptableOrUnknown(data['uuid']!, _uuidMeta),
      );
    } else if (isInserting) {
      context.missing(_uuidMeta);
    }
    if (data.containsKey('canonical_key')) {
      context.handle(
        _canonicalKeyMeta,
        canonicalKey.isAcceptableOrUnknown(
          data['canonical_key']!,
          _canonicalKeyMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_canonicalKeyMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('asset_type')) {
      context.handle(
        _assetTypeMeta,
        assetType.isAcceptableOrUnknown(data['asset_type']!, _assetTypeMeta),
      );
    } else if (isInserting) {
      context.missing(_assetTypeMeta);
    }
    if (data.containsKey('pricing_mode')) {
      context.handle(
        _pricingModeMeta,
        pricingMode.isAcceptableOrUnknown(
          data['pricing_mode']!,
          _pricingModeMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_pricingModeMeta);
    }
    if (data.containsKey('market_source')) {
      context.handle(
        _marketSourceMeta,
        marketSource.isAcceptableOrUnknown(
          data['market_source']!,
          _marketSourceMeta,
        ),
      );
    }
    if (data.containsKey('symbol')) {
      context.handle(
        _symbolMeta,
        symbol.isAcceptableOrUnknown(data['symbol']!, _symbolMeta),
      );
    }
    if (data.containsKey('currency')) {
      context.handle(
        _currencyMeta,
        currency.isAcceptableOrUnknown(data['currency']!, _currencyMeta),
      );
    }
    if (data.containsKey('exposure_category')) {
      context.handle(
        _exposureCategoryMeta,
        exposureCategory.isAcceptableOrUnknown(
          data['exposure_category']!,
          _exposureCategoryMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {uuid};
  @override
  InstrumentRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return InstrumentRow(
      uuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uuid'],
      )!,
      canonicalKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}canonical_key'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      assetType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}asset_type'],
      )!,
      pricingMode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pricing_mode'],
      )!,
      marketSource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}market_source'],
      )!,
      symbol: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}symbol'],
      ),
      currency: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}currency'],
      )!,
      exposureCategory: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}exposure_category'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $InstrumentsTable createAlias(String alias) {
    return $InstrumentsTable(attachedDatabase, alias);
  }
}

class InstrumentRow extends DataClass implements Insertable<InstrumentRow> {
  final String uuid;
  final String canonicalKey;
  final String name;
  final String assetType;
  final String pricingMode;
  final String marketSource;
  final String? symbol;
  final String currency;
  final String? exposureCategory;
  final DateTime createdAt;
  final DateTime updatedAt;
  const InstrumentRow({
    required this.uuid,
    required this.canonicalKey,
    required this.name,
    required this.assetType,
    required this.pricingMode,
    required this.marketSource,
    this.symbol,
    required this.currency,
    this.exposureCategory,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['uuid'] = Variable<String>(uuid);
    map['canonical_key'] = Variable<String>(canonicalKey);
    map['name'] = Variable<String>(name);
    map['asset_type'] = Variable<String>(assetType);
    map['pricing_mode'] = Variable<String>(pricingMode);
    map['market_source'] = Variable<String>(marketSource);
    if (!nullToAbsent || symbol != null) {
      map['symbol'] = Variable<String>(symbol);
    }
    map['currency'] = Variable<String>(currency);
    if (!nullToAbsent || exposureCategory != null) {
      map['exposure_category'] = Variable<String>(exposureCategory);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  InstrumentsCompanion toCompanion(bool nullToAbsent) {
    return InstrumentsCompanion(
      uuid: Value(uuid),
      canonicalKey: Value(canonicalKey),
      name: Value(name),
      assetType: Value(assetType),
      pricingMode: Value(pricingMode),
      marketSource: Value(marketSource),
      symbol: symbol == null && nullToAbsent
          ? const Value.absent()
          : Value(symbol),
      currency: Value(currency),
      exposureCategory: exposureCategory == null && nullToAbsent
          ? const Value.absent()
          : Value(exposureCategory),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory InstrumentRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return InstrumentRow(
      uuid: serializer.fromJson<String>(json['uuid']),
      canonicalKey: serializer.fromJson<String>(json['canonicalKey']),
      name: serializer.fromJson<String>(json['name']),
      assetType: serializer.fromJson<String>(json['assetType']),
      pricingMode: serializer.fromJson<String>(json['pricingMode']),
      marketSource: serializer.fromJson<String>(json['marketSource']),
      symbol: serializer.fromJson<String?>(json['symbol']),
      currency: serializer.fromJson<String>(json['currency']),
      exposureCategory: serializer.fromJson<String?>(json['exposureCategory']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'uuid': serializer.toJson<String>(uuid),
      'canonicalKey': serializer.toJson<String>(canonicalKey),
      'name': serializer.toJson<String>(name),
      'assetType': serializer.toJson<String>(assetType),
      'pricingMode': serializer.toJson<String>(pricingMode),
      'marketSource': serializer.toJson<String>(marketSource),
      'symbol': serializer.toJson<String?>(symbol),
      'currency': serializer.toJson<String>(currency),
      'exposureCategory': serializer.toJson<String?>(exposureCategory),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  InstrumentRow copyWith({
    String? uuid,
    String? canonicalKey,
    String? name,
    String? assetType,
    String? pricingMode,
    String? marketSource,
    Value<String?> symbol = const Value.absent(),
    String? currency,
    Value<String?> exposureCategory = const Value.absent(),
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => InstrumentRow(
    uuid: uuid ?? this.uuid,
    canonicalKey: canonicalKey ?? this.canonicalKey,
    name: name ?? this.name,
    assetType: assetType ?? this.assetType,
    pricingMode: pricingMode ?? this.pricingMode,
    marketSource: marketSource ?? this.marketSource,
    symbol: symbol.present ? symbol.value : this.symbol,
    currency: currency ?? this.currency,
    exposureCategory: exposureCategory.present
        ? exposureCategory.value
        : this.exposureCategory,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  InstrumentRow copyWithCompanion(InstrumentsCompanion data) {
    return InstrumentRow(
      uuid: data.uuid.present ? data.uuid.value : this.uuid,
      canonicalKey: data.canonicalKey.present
          ? data.canonicalKey.value
          : this.canonicalKey,
      name: data.name.present ? data.name.value : this.name,
      assetType: data.assetType.present ? data.assetType.value : this.assetType,
      pricingMode: data.pricingMode.present
          ? data.pricingMode.value
          : this.pricingMode,
      marketSource: data.marketSource.present
          ? data.marketSource.value
          : this.marketSource,
      symbol: data.symbol.present ? data.symbol.value : this.symbol,
      currency: data.currency.present ? data.currency.value : this.currency,
      exposureCategory: data.exposureCategory.present
          ? data.exposureCategory.value
          : this.exposureCategory,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('InstrumentRow(')
          ..write('uuid: $uuid, ')
          ..write('canonicalKey: $canonicalKey, ')
          ..write('name: $name, ')
          ..write('assetType: $assetType, ')
          ..write('pricingMode: $pricingMode, ')
          ..write('marketSource: $marketSource, ')
          ..write('symbol: $symbol, ')
          ..write('currency: $currency, ')
          ..write('exposureCategory: $exposureCategory, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    uuid,
    canonicalKey,
    name,
    assetType,
    pricingMode,
    marketSource,
    symbol,
    currency,
    exposureCategory,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is InstrumentRow &&
          other.uuid == this.uuid &&
          other.canonicalKey == this.canonicalKey &&
          other.name == this.name &&
          other.assetType == this.assetType &&
          other.pricingMode == this.pricingMode &&
          other.marketSource == this.marketSource &&
          other.symbol == this.symbol &&
          other.currency == this.currency &&
          other.exposureCategory == this.exposureCategory &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class InstrumentsCompanion extends UpdateCompanion<InstrumentRow> {
  final Value<String> uuid;
  final Value<String> canonicalKey;
  final Value<String> name;
  final Value<String> assetType;
  final Value<String> pricingMode;
  final Value<String> marketSource;
  final Value<String?> symbol;
  final Value<String> currency;
  final Value<String?> exposureCategory;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const InstrumentsCompanion({
    this.uuid = const Value.absent(),
    this.canonicalKey = const Value.absent(),
    this.name = const Value.absent(),
    this.assetType = const Value.absent(),
    this.pricingMode = const Value.absent(),
    this.marketSource = const Value.absent(),
    this.symbol = const Value.absent(),
    this.currency = const Value.absent(),
    this.exposureCategory = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  InstrumentsCompanion.insert({
    required String uuid,
    required String canonicalKey,
    required String name,
    required String assetType,
    required String pricingMode,
    this.marketSource = const Value.absent(),
    this.symbol = const Value.absent(),
    this.currency = const Value.absent(),
    this.exposureCategory = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : uuid = Value(uuid),
       canonicalKey = Value(canonicalKey),
       name = Value(name),
       assetType = Value(assetType),
       pricingMode = Value(pricingMode);
  static Insertable<InstrumentRow> custom({
    Expression<String>? uuid,
    Expression<String>? canonicalKey,
    Expression<String>? name,
    Expression<String>? assetType,
    Expression<String>? pricingMode,
    Expression<String>? marketSource,
    Expression<String>? symbol,
    Expression<String>? currency,
    Expression<String>? exposureCategory,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (uuid != null) 'uuid': uuid,
      if (canonicalKey != null) 'canonical_key': canonicalKey,
      if (name != null) 'name': name,
      if (assetType != null) 'asset_type': assetType,
      if (pricingMode != null) 'pricing_mode': pricingMode,
      if (marketSource != null) 'market_source': marketSource,
      if (symbol != null) 'symbol': symbol,
      if (currency != null) 'currency': currency,
      if (exposureCategory != null) 'exposure_category': exposureCategory,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  InstrumentsCompanion copyWith({
    Value<String>? uuid,
    Value<String>? canonicalKey,
    Value<String>? name,
    Value<String>? assetType,
    Value<String>? pricingMode,
    Value<String>? marketSource,
    Value<String?>? symbol,
    Value<String>? currency,
    Value<String?>? exposureCategory,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return InstrumentsCompanion(
      uuid: uuid ?? this.uuid,
      canonicalKey: canonicalKey ?? this.canonicalKey,
      name: name ?? this.name,
      assetType: assetType ?? this.assetType,
      pricingMode: pricingMode ?? this.pricingMode,
      marketSource: marketSource ?? this.marketSource,
      symbol: symbol ?? this.symbol,
      currency: currency ?? this.currency,
      exposureCategory: exposureCategory ?? this.exposureCategory,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (uuid.present) {
      map['uuid'] = Variable<String>(uuid.value);
    }
    if (canonicalKey.present) {
      map['canonical_key'] = Variable<String>(canonicalKey.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (assetType.present) {
      map['asset_type'] = Variable<String>(assetType.value);
    }
    if (pricingMode.present) {
      map['pricing_mode'] = Variable<String>(pricingMode.value);
    }
    if (marketSource.present) {
      map['market_source'] = Variable<String>(marketSource.value);
    }
    if (symbol.present) {
      map['symbol'] = Variable<String>(symbol.value);
    }
    if (currency.present) {
      map['currency'] = Variable<String>(currency.value);
    }
    if (exposureCategory.present) {
      map['exposure_category'] = Variable<String>(exposureCategory.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('InstrumentsCompanion(')
          ..write('uuid: $uuid, ')
          ..write('canonicalKey: $canonicalKey, ')
          ..write('name: $name, ')
          ..write('assetType: $assetType, ')
          ..write('pricingMode: $pricingMode, ')
          ..write('marketSource: $marketSource, ')
          ..write('symbol: $symbol, ')
          ..write('currency: $currency, ')
          ..write('exposureCategory: $exposureCategory, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HoldingsTable extends Holdings
    with TableInfo<$HoldingsTable, HoldingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HoldingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _uuidMeta = const VerificationMeta('uuid');
  @override
  late final GeneratedColumn<String> uuid = GeneratedColumn<String>(
    'uuid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _instrumentUuidMeta = const VerificationMeta(
    'instrumentUuid',
  );
  @override
  late final GeneratedColumn<String> instrumentUuid = GeneratedColumn<String>(
    'instrument_uuid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<int> accountId = GeneratedColumn<int>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES accounts (id)',
    ),
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    additionalChecks: GeneratedColumn.checkTextLength(
      minTextLength: 1,
      maxTextLength: 64,
    ),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _assetTypeMeta = const VerificationMeta(
    'assetType',
  );
  @override
  late final GeneratedColumn<String> assetType = GeneratedColumn<String>(
    'asset_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _marketSourceMeta = const VerificationMeta(
    'marketSource',
  );
  @override
  late final GeneratedColumn<String> marketSource = GeneratedColumn<String>(
    'market_source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('manual'),
  );
  static const VerificationMeta _symbolMeta = const VerificationMeta('symbol');
  @override
  late final GeneratedColumn<String> symbol = GeneratedColumn<String>(
    'symbol',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _quantityMeta = const VerificationMeta(
    'quantity',
  );
  @override
  late final GeneratedColumn<double> quantity = GeneratedColumn<double>(
    'quantity',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _costPriceMeta = const VerificationMeta(
    'costPrice',
  );
  @override
  late final GeneratedColumn<double> costPrice = GeneratedColumn<double>(
    'cost_price',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _latestPriceMeta = const VerificationMeta(
    'latestPrice',
  );
  @override
  late final GeneratedColumn<double> latestPrice = GeneratedColumn<double>(
    'latest_price',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _manualNavHistoryMeta = const VerificationMeta(
    'manualNavHistory',
  );
  @override
  late final GeneratedColumn<String> manualNavHistory = GeneratedColumn<String>(
    'manual_nav_history',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _currencyMeta = const VerificationMeta(
    'currency',
  );
  @override
  late final GeneratedColumn<String> currency = GeneratedColumn<String>(
    'currency',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('CNY'),
  );
  static const VerificationMeta _costFxRateMeta = const VerificationMeta(
    'costFxRate',
  );
  @override
  late final GeneratedColumn<double> costFxRate = GeneratedColumn<double>(
    'cost_fx_rate',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _purchaseDateMeta = const VerificationMeta(
    'purchaseDate',
  );
  @override
  late final GeneratedColumn<DateTime> purchaseDate = GeneratedColumn<DateTime>(
    'purchase_date',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _riskLevelMeta = const VerificationMeta(
    'riskLevel',
  );
  @override
  late final GeneratedColumn<String> riskLevel = GeneratedColumn<String>(
    'risk_level',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _categoryOverrideMeta = const VerificationMeta(
    'categoryOverride',
  );
  @override
  late final GeneratedColumn<String> categoryOverride = GeneratedColumn<String>(
    'category_override',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _archivedMeta = const VerificationMeta(
    'archived',
  );
  @override
  late final GeneratedColumn<bool> archived = GeneratedColumn<bool>(
    'archived',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("archived" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _costRecordedMeta = const VerificationMeta(
    'costRecorded',
  );
  @override
  late final GeneratedColumn<bool> costRecorded = GeneratedColumn<bool>(
    'cost_recorded',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("cost_recorded" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    uuid,
    instrumentUuid,
    accountId,
    name,
    assetType,
    marketSource,
    symbol,
    quantity,
    costPrice,
    latestPrice,
    manualNavHistory,
    currency,
    costFxRate,
    purchaseDate,
    riskLevel,
    categoryOverride,
    note,
    archived,
    costRecorded,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'holdings';
  @override
  VerificationContext validateIntegrity(
    Insertable<HoldingRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('uuid')) {
      context.handle(
        _uuidMeta,
        uuid.isAcceptableOrUnknown(data['uuid']!, _uuidMeta),
      );
    }
    if (data.containsKey('instrument_uuid')) {
      context.handle(
        _instrumentUuidMeta,
        instrumentUuid.isAcceptableOrUnknown(
          data['instrument_uuid']!,
          _instrumentUuidMeta,
        ),
      );
    }
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('asset_type')) {
      context.handle(
        _assetTypeMeta,
        assetType.isAcceptableOrUnknown(data['asset_type']!, _assetTypeMeta),
      );
    } else if (isInserting) {
      context.missing(_assetTypeMeta);
    }
    if (data.containsKey('market_source')) {
      context.handle(
        _marketSourceMeta,
        marketSource.isAcceptableOrUnknown(
          data['market_source']!,
          _marketSourceMeta,
        ),
      );
    }
    if (data.containsKey('symbol')) {
      context.handle(
        _symbolMeta,
        symbol.isAcceptableOrUnknown(data['symbol']!, _symbolMeta),
      );
    }
    if (data.containsKey('quantity')) {
      context.handle(
        _quantityMeta,
        quantity.isAcceptableOrUnknown(data['quantity']!, _quantityMeta),
      );
    }
    if (data.containsKey('cost_price')) {
      context.handle(
        _costPriceMeta,
        costPrice.isAcceptableOrUnknown(data['cost_price']!, _costPriceMeta),
      );
    }
    if (data.containsKey('latest_price')) {
      context.handle(
        _latestPriceMeta,
        latestPrice.isAcceptableOrUnknown(
          data['latest_price']!,
          _latestPriceMeta,
        ),
      );
    }
    if (data.containsKey('manual_nav_history')) {
      context.handle(
        _manualNavHistoryMeta,
        manualNavHistory.isAcceptableOrUnknown(
          data['manual_nav_history']!,
          _manualNavHistoryMeta,
        ),
      );
    }
    if (data.containsKey('currency')) {
      context.handle(
        _currencyMeta,
        currency.isAcceptableOrUnknown(data['currency']!, _currencyMeta),
      );
    }
    if (data.containsKey('cost_fx_rate')) {
      context.handle(
        _costFxRateMeta,
        costFxRate.isAcceptableOrUnknown(
          data['cost_fx_rate']!,
          _costFxRateMeta,
        ),
      );
    }
    if (data.containsKey('purchase_date')) {
      context.handle(
        _purchaseDateMeta,
        purchaseDate.isAcceptableOrUnknown(
          data['purchase_date']!,
          _purchaseDateMeta,
        ),
      );
    }
    if (data.containsKey('risk_level')) {
      context.handle(
        _riskLevelMeta,
        riskLevel.isAcceptableOrUnknown(data['risk_level']!, _riskLevelMeta),
      );
    }
    if (data.containsKey('category_override')) {
      context.handle(
        _categoryOverrideMeta,
        categoryOverride.isAcceptableOrUnknown(
          data['category_override']!,
          _categoryOverrideMeta,
        ),
      );
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('archived')) {
      context.handle(
        _archivedMeta,
        archived.isAcceptableOrUnknown(data['archived']!, _archivedMeta),
      );
    }
    if (data.containsKey('cost_recorded')) {
      context.handle(
        _costRecordedMeta,
        costRecorded.isAcceptableOrUnknown(
          data['cost_recorded']!,
          _costRecordedMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  HoldingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HoldingRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      uuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uuid'],
      ),
      instrumentUuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}instrument_uuid'],
      ),
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}account_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      assetType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}asset_type'],
      )!,
      marketSource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}market_source'],
      )!,
      symbol: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}symbol'],
      ),
      quantity: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}quantity'],
      )!,
      costPrice: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}cost_price'],
      )!,
      latestPrice: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}latest_price'],
      )!,
      manualNavHistory: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}manual_nav_history'],
      ),
      currency: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}currency'],
      )!,
      costFxRate: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}cost_fx_rate'],
      ),
      purchaseDate: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}purchase_date'],
      ),
      riskLevel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}risk_level'],
      ),
      categoryOverride: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}category_override'],
      ),
      note: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      ),
      archived: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}archived'],
      )!,
      costRecorded: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}cost_recorded'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $HoldingsTable createAlias(String alias) {
    return $HoldingsTable(attachedDatabase, alias);
  }
}

class HoldingRow extends DataClass implements Insertable<HoldingRow> {
  final int id;
  final String? uuid;
  final String? instrumentUuid;
  final int accountId;
  final String name;
  final String assetType;
  final String marketSource;
  final String? symbol;
  final double quantity;
  final double costPrice;
  final double latestPrice;
  final String? manualNavHistory;
  final String currency;

  /// Foreign-currency -> CNY exchange rate recorded at purchase time, used
  /// for the cost-basis conversion. Null falls back to the current rate.
  final double? costFxRate;
  final DateTime? purchaseDate;
  final String? riskLevel;

  /// Manual override of the holding's allocation category (an
  /// [AssetCategory.storageName]). Null = derive it from [assetType].
  ///
  /// The asset type says how a holding is recorded and priced; the category
  /// says where it counts in the allocation view, the 配置比例 alert and the
  /// category filter. An ETF carries the *product* type (场内基金 — Sina-
  /// priced, share-based) while its exposure may sit elsewhere: a 黄金ETF /
  /// 豆粕ETF is 黄金 / 商品 for allocation even though its product type is a
  /// fund. Mirrors the [riskLevel] manual override.
  final String? categoryOverride;
  final String? note;

  /// Archived holdings stay in the database (and in the earnings calendar)
  /// but are hidden from the default holdings views.
  final bool archived;

  /// Whether [costPrice] was ever explicitly recorded.
  ///
  /// For amount-based holdings the column defaults to 0, so a bare 0 doubles
  /// as "never recorded" — which makes a genuinely zero principal (a gift, a
  /// windfall, an account funded from nothing) indistinguishable from an
  /// unfilled field, and hides its full gain: the read falls back to the
  /// balance and reports 0 profit. This flag separates the two. It only
  /// matters when [costPrice] is 0 — any positive cost is authoritative on
  /// its own (see `effectivePrincipal`). Share-based holdings use it to mark
  /// whether the per-unit cost is real rather than an unset 0.
  final bool costRecorded;
  final DateTime createdAt;
  final DateTime updatedAt;
  const HoldingRow({
    required this.id,
    this.uuid,
    this.instrumentUuid,
    required this.accountId,
    required this.name,
    required this.assetType,
    required this.marketSource,
    this.symbol,
    required this.quantity,
    required this.costPrice,
    required this.latestPrice,
    this.manualNavHistory,
    required this.currency,
    this.costFxRate,
    this.purchaseDate,
    this.riskLevel,
    this.categoryOverride,
    this.note,
    required this.archived,
    required this.costRecorded,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    if (!nullToAbsent || uuid != null) {
      map['uuid'] = Variable<String>(uuid);
    }
    if (!nullToAbsent || instrumentUuid != null) {
      map['instrument_uuid'] = Variable<String>(instrumentUuid);
    }
    map['account_id'] = Variable<int>(accountId);
    map['name'] = Variable<String>(name);
    map['asset_type'] = Variable<String>(assetType);
    map['market_source'] = Variable<String>(marketSource);
    if (!nullToAbsent || symbol != null) {
      map['symbol'] = Variable<String>(symbol);
    }
    map['quantity'] = Variable<double>(quantity);
    map['cost_price'] = Variable<double>(costPrice);
    map['latest_price'] = Variable<double>(latestPrice);
    if (!nullToAbsent || manualNavHistory != null) {
      map['manual_nav_history'] = Variable<String>(manualNavHistory);
    }
    map['currency'] = Variable<String>(currency);
    if (!nullToAbsent || costFxRate != null) {
      map['cost_fx_rate'] = Variable<double>(costFxRate);
    }
    if (!nullToAbsent || purchaseDate != null) {
      map['purchase_date'] = Variable<DateTime>(purchaseDate);
    }
    if (!nullToAbsent || riskLevel != null) {
      map['risk_level'] = Variable<String>(riskLevel);
    }
    if (!nullToAbsent || categoryOverride != null) {
      map['category_override'] = Variable<String>(categoryOverride);
    }
    if (!nullToAbsent || note != null) {
      map['note'] = Variable<String>(note);
    }
    map['archived'] = Variable<bool>(archived);
    map['cost_recorded'] = Variable<bool>(costRecorded);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  HoldingsCompanion toCompanion(bool nullToAbsent) {
    return HoldingsCompanion(
      id: Value(id),
      uuid: uuid == null && nullToAbsent ? const Value.absent() : Value(uuid),
      instrumentUuid: instrumentUuid == null && nullToAbsent
          ? const Value.absent()
          : Value(instrumentUuid),
      accountId: Value(accountId),
      name: Value(name),
      assetType: Value(assetType),
      marketSource: Value(marketSource),
      symbol: symbol == null && nullToAbsent
          ? const Value.absent()
          : Value(symbol),
      quantity: Value(quantity),
      costPrice: Value(costPrice),
      latestPrice: Value(latestPrice),
      manualNavHistory: manualNavHistory == null && nullToAbsent
          ? const Value.absent()
          : Value(manualNavHistory),
      currency: Value(currency),
      costFxRate: costFxRate == null && nullToAbsent
          ? const Value.absent()
          : Value(costFxRate),
      purchaseDate: purchaseDate == null && nullToAbsent
          ? const Value.absent()
          : Value(purchaseDate),
      riskLevel: riskLevel == null && nullToAbsent
          ? const Value.absent()
          : Value(riskLevel),
      categoryOverride: categoryOverride == null && nullToAbsent
          ? const Value.absent()
          : Value(categoryOverride),
      note: note == null && nullToAbsent ? const Value.absent() : Value(note),
      archived: Value(archived),
      costRecorded: Value(costRecorded),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory HoldingRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HoldingRow(
      id: serializer.fromJson<int>(json['id']),
      uuid: serializer.fromJson<String?>(json['uuid']),
      instrumentUuid: serializer.fromJson<String?>(json['instrumentUuid']),
      accountId: serializer.fromJson<int>(json['accountId']),
      name: serializer.fromJson<String>(json['name']),
      assetType: serializer.fromJson<String>(json['assetType']),
      marketSource: serializer.fromJson<String>(json['marketSource']),
      symbol: serializer.fromJson<String?>(json['symbol']),
      quantity: serializer.fromJson<double>(json['quantity']),
      costPrice: serializer.fromJson<double>(json['costPrice']),
      latestPrice: serializer.fromJson<double>(json['latestPrice']),
      manualNavHistory: serializer.fromJson<String?>(json['manualNavHistory']),
      currency: serializer.fromJson<String>(json['currency']),
      costFxRate: serializer.fromJson<double?>(json['costFxRate']),
      purchaseDate: serializer.fromJson<DateTime?>(json['purchaseDate']),
      riskLevel: serializer.fromJson<String?>(json['riskLevel']),
      categoryOverride: serializer.fromJson<String?>(json['categoryOverride']),
      note: serializer.fromJson<String?>(json['note']),
      archived: serializer.fromJson<bool>(json['archived']),
      costRecorded: serializer.fromJson<bool>(json['costRecorded']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'uuid': serializer.toJson<String?>(uuid),
      'instrumentUuid': serializer.toJson<String?>(instrumentUuid),
      'accountId': serializer.toJson<int>(accountId),
      'name': serializer.toJson<String>(name),
      'assetType': serializer.toJson<String>(assetType),
      'marketSource': serializer.toJson<String>(marketSource),
      'symbol': serializer.toJson<String?>(symbol),
      'quantity': serializer.toJson<double>(quantity),
      'costPrice': serializer.toJson<double>(costPrice),
      'latestPrice': serializer.toJson<double>(latestPrice),
      'manualNavHistory': serializer.toJson<String?>(manualNavHistory),
      'currency': serializer.toJson<String>(currency),
      'costFxRate': serializer.toJson<double?>(costFxRate),
      'purchaseDate': serializer.toJson<DateTime?>(purchaseDate),
      'riskLevel': serializer.toJson<String?>(riskLevel),
      'categoryOverride': serializer.toJson<String?>(categoryOverride),
      'note': serializer.toJson<String?>(note),
      'archived': serializer.toJson<bool>(archived),
      'costRecorded': serializer.toJson<bool>(costRecorded),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  HoldingRow copyWith({
    int? id,
    Value<String?> uuid = const Value.absent(),
    Value<String?> instrumentUuid = const Value.absent(),
    int? accountId,
    String? name,
    String? assetType,
    String? marketSource,
    Value<String?> symbol = const Value.absent(),
    double? quantity,
    double? costPrice,
    double? latestPrice,
    Value<String?> manualNavHistory = const Value.absent(),
    String? currency,
    Value<double?> costFxRate = const Value.absent(),
    Value<DateTime?> purchaseDate = const Value.absent(),
    Value<String?> riskLevel = const Value.absent(),
    Value<String?> categoryOverride = const Value.absent(),
    Value<String?> note = const Value.absent(),
    bool? archived,
    bool? costRecorded,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => HoldingRow(
    id: id ?? this.id,
    uuid: uuid.present ? uuid.value : this.uuid,
    instrumentUuid: instrumentUuid.present
        ? instrumentUuid.value
        : this.instrumentUuid,
    accountId: accountId ?? this.accountId,
    name: name ?? this.name,
    assetType: assetType ?? this.assetType,
    marketSource: marketSource ?? this.marketSource,
    symbol: symbol.present ? symbol.value : this.symbol,
    quantity: quantity ?? this.quantity,
    costPrice: costPrice ?? this.costPrice,
    latestPrice: latestPrice ?? this.latestPrice,
    manualNavHistory: manualNavHistory.present
        ? manualNavHistory.value
        : this.manualNavHistory,
    currency: currency ?? this.currency,
    costFxRate: costFxRate.present ? costFxRate.value : this.costFxRate,
    purchaseDate: purchaseDate.present ? purchaseDate.value : this.purchaseDate,
    riskLevel: riskLevel.present ? riskLevel.value : this.riskLevel,
    categoryOverride: categoryOverride.present
        ? categoryOverride.value
        : this.categoryOverride,
    note: note.present ? note.value : this.note,
    archived: archived ?? this.archived,
    costRecorded: costRecorded ?? this.costRecorded,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  HoldingRow copyWithCompanion(HoldingsCompanion data) {
    return HoldingRow(
      id: data.id.present ? data.id.value : this.id,
      uuid: data.uuid.present ? data.uuid.value : this.uuid,
      instrumentUuid: data.instrumentUuid.present
          ? data.instrumentUuid.value
          : this.instrumentUuid,
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      name: data.name.present ? data.name.value : this.name,
      assetType: data.assetType.present ? data.assetType.value : this.assetType,
      marketSource: data.marketSource.present
          ? data.marketSource.value
          : this.marketSource,
      symbol: data.symbol.present ? data.symbol.value : this.symbol,
      quantity: data.quantity.present ? data.quantity.value : this.quantity,
      costPrice: data.costPrice.present ? data.costPrice.value : this.costPrice,
      latestPrice: data.latestPrice.present
          ? data.latestPrice.value
          : this.latestPrice,
      manualNavHistory: data.manualNavHistory.present
          ? data.manualNavHistory.value
          : this.manualNavHistory,
      currency: data.currency.present ? data.currency.value : this.currency,
      costFxRate: data.costFxRate.present
          ? data.costFxRate.value
          : this.costFxRate,
      purchaseDate: data.purchaseDate.present
          ? data.purchaseDate.value
          : this.purchaseDate,
      riskLevel: data.riskLevel.present ? data.riskLevel.value : this.riskLevel,
      categoryOverride: data.categoryOverride.present
          ? data.categoryOverride.value
          : this.categoryOverride,
      note: data.note.present ? data.note.value : this.note,
      archived: data.archived.present ? data.archived.value : this.archived,
      costRecorded: data.costRecorded.present
          ? data.costRecorded.value
          : this.costRecorded,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HoldingRow(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('instrumentUuid: $instrumentUuid, ')
          ..write('accountId: $accountId, ')
          ..write('name: $name, ')
          ..write('assetType: $assetType, ')
          ..write('marketSource: $marketSource, ')
          ..write('symbol: $symbol, ')
          ..write('quantity: $quantity, ')
          ..write('costPrice: $costPrice, ')
          ..write('latestPrice: $latestPrice, ')
          ..write('manualNavHistory: $manualNavHistory, ')
          ..write('currency: $currency, ')
          ..write('costFxRate: $costFxRate, ')
          ..write('purchaseDate: $purchaseDate, ')
          ..write('riskLevel: $riskLevel, ')
          ..write('categoryOverride: $categoryOverride, ')
          ..write('note: $note, ')
          ..write('archived: $archived, ')
          ..write('costRecorded: $costRecorded, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    uuid,
    instrumentUuid,
    accountId,
    name,
    assetType,
    marketSource,
    symbol,
    quantity,
    costPrice,
    latestPrice,
    manualNavHistory,
    currency,
    costFxRate,
    purchaseDate,
    riskLevel,
    categoryOverride,
    note,
    archived,
    costRecorded,
    createdAt,
    updatedAt,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HoldingRow &&
          other.id == this.id &&
          other.uuid == this.uuid &&
          other.instrumentUuid == this.instrumentUuid &&
          other.accountId == this.accountId &&
          other.name == this.name &&
          other.assetType == this.assetType &&
          other.marketSource == this.marketSource &&
          other.symbol == this.symbol &&
          other.quantity == this.quantity &&
          other.costPrice == this.costPrice &&
          other.latestPrice == this.latestPrice &&
          other.manualNavHistory == this.manualNavHistory &&
          other.currency == this.currency &&
          other.costFxRate == this.costFxRate &&
          other.purchaseDate == this.purchaseDate &&
          other.riskLevel == this.riskLevel &&
          other.categoryOverride == this.categoryOverride &&
          other.note == this.note &&
          other.archived == this.archived &&
          other.costRecorded == this.costRecorded &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class HoldingsCompanion extends UpdateCompanion<HoldingRow> {
  final Value<int> id;
  final Value<String?> uuid;
  final Value<String?> instrumentUuid;
  final Value<int> accountId;
  final Value<String> name;
  final Value<String> assetType;
  final Value<String> marketSource;
  final Value<String?> symbol;
  final Value<double> quantity;
  final Value<double> costPrice;
  final Value<double> latestPrice;
  final Value<String?> manualNavHistory;
  final Value<String> currency;
  final Value<double?> costFxRate;
  final Value<DateTime?> purchaseDate;
  final Value<String?> riskLevel;
  final Value<String?> categoryOverride;
  final Value<String?> note;
  final Value<bool> archived;
  final Value<bool> costRecorded;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  const HoldingsCompanion({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    this.instrumentUuid = const Value.absent(),
    this.accountId = const Value.absent(),
    this.name = const Value.absent(),
    this.assetType = const Value.absent(),
    this.marketSource = const Value.absent(),
    this.symbol = const Value.absent(),
    this.quantity = const Value.absent(),
    this.costPrice = const Value.absent(),
    this.latestPrice = const Value.absent(),
    this.manualNavHistory = const Value.absent(),
    this.currency = const Value.absent(),
    this.costFxRate = const Value.absent(),
    this.purchaseDate = const Value.absent(),
    this.riskLevel = const Value.absent(),
    this.categoryOverride = const Value.absent(),
    this.note = const Value.absent(),
    this.archived = const Value.absent(),
    this.costRecorded = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
  });
  HoldingsCompanion.insert({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    this.instrumentUuid = const Value.absent(),
    required int accountId,
    required String name,
    required String assetType,
    this.marketSource = const Value.absent(),
    this.symbol = const Value.absent(),
    this.quantity = const Value.absent(),
    this.costPrice = const Value.absent(),
    this.latestPrice = const Value.absent(),
    this.manualNavHistory = const Value.absent(),
    this.currency = const Value.absent(),
    this.costFxRate = const Value.absent(),
    this.purchaseDate = const Value.absent(),
    this.riskLevel = const Value.absent(),
    this.categoryOverride = const Value.absent(),
    this.note = const Value.absent(),
    this.archived = const Value.absent(),
    this.costRecorded = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
  }) : accountId = Value(accountId),
       name = Value(name),
       assetType = Value(assetType);
  static Insertable<HoldingRow> custom({
    Expression<int>? id,
    Expression<String>? uuid,
    Expression<String>? instrumentUuid,
    Expression<int>? accountId,
    Expression<String>? name,
    Expression<String>? assetType,
    Expression<String>? marketSource,
    Expression<String>? symbol,
    Expression<double>? quantity,
    Expression<double>? costPrice,
    Expression<double>? latestPrice,
    Expression<String>? manualNavHistory,
    Expression<String>? currency,
    Expression<double>? costFxRate,
    Expression<DateTime>? purchaseDate,
    Expression<String>? riskLevel,
    Expression<String>? categoryOverride,
    Expression<String>? note,
    Expression<bool>? archived,
    Expression<bool>? costRecorded,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (uuid != null) 'uuid': uuid,
      if (instrumentUuid != null) 'instrument_uuid': instrumentUuid,
      if (accountId != null) 'account_id': accountId,
      if (name != null) 'name': name,
      if (assetType != null) 'asset_type': assetType,
      if (marketSource != null) 'market_source': marketSource,
      if (symbol != null) 'symbol': symbol,
      if (quantity != null) 'quantity': quantity,
      if (costPrice != null) 'cost_price': costPrice,
      if (latestPrice != null) 'latest_price': latestPrice,
      if (manualNavHistory != null) 'manual_nav_history': manualNavHistory,
      if (currency != null) 'currency': currency,
      if (costFxRate != null) 'cost_fx_rate': costFxRate,
      if (purchaseDate != null) 'purchase_date': purchaseDate,
      if (riskLevel != null) 'risk_level': riskLevel,
      if (categoryOverride != null) 'category_override': categoryOverride,
      if (note != null) 'note': note,
      if (archived != null) 'archived': archived,
      if (costRecorded != null) 'cost_recorded': costRecorded,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
    });
  }

  HoldingsCompanion copyWith({
    Value<int>? id,
    Value<String?>? uuid,
    Value<String?>? instrumentUuid,
    Value<int>? accountId,
    Value<String>? name,
    Value<String>? assetType,
    Value<String>? marketSource,
    Value<String?>? symbol,
    Value<double>? quantity,
    Value<double>? costPrice,
    Value<double>? latestPrice,
    Value<String?>? manualNavHistory,
    Value<String>? currency,
    Value<double?>? costFxRate,
    Value<DateTime?>? purchaseDate,
    Value<String?>? riskLevel,
    Value<String?>? categoryOverride,
    Value<String?>? note,
    Value<bool>? archived,
    Value<bool>? costRecorded,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
  }) {
    return HoldingsCompanion(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      instrumentUuid: instrumentUuid ?? this.instrumentUuid,
      accountId: accountId ?? this.accountId,
      name: name ?? this.name,
      assetType: assetType ?? this.assetType,
      marketSource: marketSource ?? this.marketSource,
      symbol: symbol ?? this.symbol,
      quantity: quantity ?? this.quantity,
      costPrice: costPrice ?? this.costPrice,
      latestPrice: latestPrice ?? this.latestPrice,
      manualNavHistory: manualNavHistory ?? this.manualNavHistory,
      currency: currency ?? this.currency,
      costFxRate: costFxRate ?? this.costFxRate,
      purchaseDate: purchaseDate ?? this.purchaseDate,
      riskLevel: riskLevel ?? this.riskLevel,
      categoryOverride: categoryOverride ?? this.categoryOverride,
      note: note ?? this.note,
      archived: archived ?? this.archived,
      costRecorded: costRecorded ?? this.costRecorded,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (uuid.present) {
      map['uuid'] = Variable<String>(uuid.value);
    }
    if (instrumentUuid.present) {
      map['instrument_uuid'] = Variable<String>(instrumentUuid.value);
    }
    if (accountId.present) {
      map['account_id'] = Variable<int>(accountId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (assetType.present) {
      map['asset_type'] = Variable<String>(assetType.value);
    }
    if (marketSource.present) {
      map['market_source'] = Variable<String>(marketSource.value);
    }
    if (symbol.present) {
      map['symbol'] = Variable<String>(symbol.value);
    }
    if (quantity.present) {
      map['quantity'] = Variable<double>(quantity.value);
    }
    if (costPrice.present) {
      map['cost_price'] = Variable<double>(costPrice.value);
    }
    if (latestPrice.present) {
      map['latest_price'] = Variable<double>(latestPrice.value);
    }
    if (manualNavHistory.present) {
      map['manual_nav_history'] = Variable<String>(manualNavHistory.value);
    }
    if (currency.present) {
      map['currency'] = Variable<String>(currency.value);
    }
    if (costFxRate.present) {
      map['cost_fx_rate'] = Variable<double>(costFxRate.value);
    }
    if (purchaseDate.present) {
      map['purchase_date'] = Variable<DateTime>(purchaseDate.value);
    }
    if (riskLevel.present) {
      map['risk_level'] = Variable<String>(riskLevel.value);
    }
    if (categoryOverride.present) {
      map['category_override'] = Variable<String>(categoryOverride.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (archived.present) {
      map['archived'] = Variable<bool>(archived.value);
    }
    if (costRecorded.present) {
      map['cost_recorded'] = Variable<bool>(costRecorded.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HoldingsCompanion(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('instrumentUuid: $instrumentUuid, ')
          ..write('accountId: $accountId, ')
          ..write('name: $name, ')
          ..write('assetType: $assetType, ')
          ..write('marketSource: $marketSource, ')
          ..write('symbol: $symbol, ')
          ..write('quantity: $quantity, ')
          ..write('costPrice: $costPrice, ')
          ..write('latestPrice: $latestPrice, ')
          ..write('manualNavHistory: $manualNavHistory, ')
          ..write('currency: $currency, ')
          ..write('costFxRate: $costFxRate, ')
          ..write('purchaseDate: $purchaseDate, ')
          ..write('riskLevel: $riskLevel, ')
          ..write('categoryOverride: $categoryOverride, ')
          ..write('note: $note, ')
          ..write('archived: $archived, ')
          ..write('costRecorded: $costRecorded, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }
}

class $TransactionsTable extends Transactions
    with TableInfo<$TransactionsTable, TransactionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TransactionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _uuidMeta = const VerificationMeta('uuid');
  @override
  late final GeneratedColumn<String> uuid = GeneratedColumn<String>(
    'uuid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<int> accountId = GeneratedColumn<int>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES accounts (id)',
    ),
  );
  static const VerificationMeta _holdingIdMeta = const VerificationMeta(
    'holdingId',
  );
  @override
  late final GeneratedColumn<int> holdingId = GeneratedColumn<int>(
    'holding_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES holdings (id)',
    ),
  );
  static const VerificationMeta _cashSourceIdMeta = const VerificationMeta(
    'cashSourceId',
  );
  @override
  late final GeneratedColumn<int> cashSourceId = GeneratedColumn<int>(
    'cash_source_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES holdings (id)',
    ),
  );
  static const VerificationMeta _cashTargetIdMeta = const VerificationMeta(
    'cashTargetId',
  );
  @override
  late final GeneratedColumn<int> cashTargetId = GeneratedColumn<int>(
    'cash_target_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES holdings (id)',
    ),
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _quantityMeta = const VerificationMeta(
    'quantity',
  );
  @override
  late final GeneratedColumn<double> quantity = GeneratedColumn<double>(
    'quantity',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _priceMeta = const VerificationMeta('price');
  @override
  late final GeneratedColumn<double> price = GeneratedColumn<double>(
    'price',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _amountMeta = const VerificationMeta('amount');
  @override
  late final GeneratedColumn<double> amount = GeneratedColumn<double>(
    'amount',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _currencyMeta = const VerificationMeta(
    'currency',
  );
  @override
  late final GeneratedColumn<String> currency = GeneratedColumn<String>(
    'currency',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('CNY'),
  );
  static const VerificationMeta _occurredAtMeta = const VerificationMeta(
    'occurredAt',
  );
  @override
  late final GeneratedColumn<DateTime> occurredAt = GeneratedColumn<DateTime>(
    'occurred_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _costMovedMeta = const VerificationMeta(
    'costMoved',
  );
  @override
  late final GeneratedColumn<bool> costMoved = GeneratedColumn<bool>(
    'cost_moved',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("cost_moved" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _costMovedAmountMeta = const VerificationMeta(
    'costMovedAmount',
  );
  @override
  late final GeneratedColumn<double> costMovedAmount = GeneratedColumn<double>(
    'cost_moved_amount',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _externalSellPrincipalMeta =
      const VerificationMeta('externalSellPrincipal');
  @override
  late final GeneratedColumn<double> externalSellPrincipal =
      GeneratedColumn<double>(
        'external_sell_principal',
        aliasedName,
        true,
        type: DriftSqlType.double,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _internalMoveMeta = const VerificationMeta(
    'internalMove',
  );
  @override
  late final GeneratedColumn<bool> internalMove = GeneratedColumn<bool>(
    'internal_move',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("internal_move" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _redemptionGroupMeta = const VerificationMeta(
    'redemptionGroup',
  );
  @override
  late final GeneratedColumn<String> redemptionGroup = GeneratedColumn<String>(
    'redemption_group',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _opensHoldingMeta = const VerificationMeta(
    'opensHolding',
  );
  @override
  late final GeneratedColumn<bool> opensHolding = GeneratedColumn<bool>(
    'opens_holding',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("opens_holding" IN (0, 1))',
    ),
  );
  static const VerificationMeta _recordedAtMicrosMeta = const VerificationMeta(
    'recordedAtMicros',
  );
  @override
  late final GeneratedColumn<int> recordedAtMicros = GeneratedColumn<int>(
    'recorded_at_micros',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _legacySyncKeyMeta = const VerificationMeta(
    'legacySyncKey',
  );
  @override
  late final GeneratedColumn<String> legacySyncKey = GeneratedColumn<String>(
    'legacy_sync_key',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _ledgerUpdatedAtMeta = const VerificationMeta(
    'ledgerUpdatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> ledgerUpdatedAt =
      GeneratedColumn<DateTime>(
        'ledger_updated_at',
        aliasedName,
        true,
        type: DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    uuid,
    accountId,
    holdingId,
    cashSourceId,
    cashTargetId,
    type,
    quantity,
    price,
    amount,
    currency,
    occurredAt,
    note,
    costMoved,
    costMovedAmount,
    externalSellPrincipal,
    internalMove,
    redemptionGroup,
    opensHolding,
    recordedAtMicros,
    legacySyncKey,
    ledgerUpdatedAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'transactions';
  @override
  VerificationContext validateIntegrity(
    Insertable<TransactionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('uuid')) {
      context.handle(
        _uuidMeta,
        uuid.isAcceptableOrUnknown(data['uuid']!, _uuidMeta),
      );
    }
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('holding_id')) {
      context.handle(
        _holdingIdMeta,
        holdingId.isAcceptableOrUnknown(data['holding_id']!, _holdingIdMeta),
      );
    }
    if (data.containsKey('cash_source_id')) {
      context.handle(
        _cashSourceIdMeta,
        cashSourceId.isAcceptableOrUnknown(
          data['cash_source_id']!,
          _cashSourceIdMeta,
        ),
      );
    }
    if (data.containsKey('cash_target_id')) {
      context.handle(
        _cashTargetIdMeta,
        cashTargetId.isAcceptableOrUnknown(
          data['cash_target_id']!,
          _cashTargetIdMeta,
        ),
      );
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('quantity')) {
      context.handle(
        _quantityMeta,
        quantity.isAcceptableOrUnknown(data['quantity']!, _quantityMeta),
      );
    }
    if (data.containsKey('price')) {
      context.handle(
        _priceMeta,
        price.isAcceptableOrUnknown(data['price']!, _priceMeta),
      );
    }
    if (data.containsKey('amount')) {
      context.handle(
        _amountMeta,
        amount.isAcceptableOrUnknown(data['amount']!, _amountMeta),
      );
    } else if (isInserting) {
      context.missing(_amountMeta);
    }
    if (data.containsKey('currency')) {
      context.handle(
        _currencyMeta,
        currency.isAcceptableOrUnknown(data['currency']!, _currencyMeta),
      );
    }
    if (data.containsKey('occurred_at')) {
      context.handle(
        _occurredAtMeta,
        occurredAt.isAcceptableOrUnknown(data['occurred_at']!, _occurredAtMeta),
      );
    } else if (isInserting) {
      context.missing(_occurredAtMeta);
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('cost_moved')) {
      context.handle(
        _costMovedMeta,
        costMoved.isAcceptableOrUnknown(data['cost_moved']!, _costMovedMeta),
      );
    }
    if (data.containsKey('cost_moved_amount')) {
      context.handle(
        _costMovedAmountMeta,
        costMovedAmount.isAcceptableOrUnknown(
          data['cost_moved_amount']!,
          _costMovedAmountMeta,
        ),
      );
    }
    if (data.containsKey('external_sell_principal')) {
      context.handle(
        _externalSellPrincipalMeta,
        externalSellPrincipal.isAcceptableOrUnknown(
          data['external_sell_principal']!,
          _externalSellPrincipalMeta,
        ),
      );
    }
    if (data.containsKey('internal_move')) {
      context.handle(
        _internalMoveMeta,
        internalMove.isAcceptableOrUnknown(
          data['internal_move']!,
          _internalMoveMeta,
        ),
      );
    }
    if (data.containsKey('redemption_group')) {
      context.handle(
        _redemptionGroupMeta,
        redemptionGroup.isAcceptableOrUnknown(
          data['redemption_group']!,
          _redemptionGroupMeta,
        ),
      );
    }
    if (data.containsKey('opens_holding')) {
      context.handle(
        _opensHoldingMeta,
        opensHolding.isAcceptableOrUnknown(
          data['opens_holding']!,
          _opensHoldingMeta,
        ),
      );
    }
    if (data.containsKey('recorded_at_micros')) {
      context.handle(
        _recordedAtMicrosMeta,
        recordedAtMicros.isAcceptableOrUnknown(
          data['recorded_at_micros']!,
          _recordedAtMicrosMeta,
        ),
      );
    }
    if (data.containsKey('legacy_sync_key')) {
      context.handle(
        _legacySyncKeyMeta,
        legacySyncKey.isAcceptableOrUnknown(
          data['legacy_sync_key']!,
          _legacySyncKeyMeta,
        ),
      );
    }
    if (data.containsKey('ledger_updated_at')) {
      context.handle(
        _ledgerUpdatedAtMeta,
        ledgerUpdatedAt.isAcceptableOrUnknown(
          data['ledger_updated_at']!,
          _ledgerUpdatedAtMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TransactionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TransactionRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      uuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uuid'],
      ),
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}account_id'],
      )!,
      holdingId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}holding_id'],
      ),
      cashSourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cash_source_id'],
      ),
      cashTargetId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cash_target_id'],
      ),
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      quantity: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}quantity'],
      ),
      price: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}price'],
      ),
      amount: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}amount'],
      )!,
      currency: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}currency'],
      )!,
      occurredAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}occurred_at'],
      )!,
      note: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      ),
      costMoved: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}cost_moved'],
      )!,
      costMovedAmount: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}cost_moved_amount'],
      ),
      externalSellPrincipal: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}external_sell_principal'],
      ),
      internalMove: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}internal_move'],
      )!,
      redemptionGroup: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}redemption_group'],
      ),
      opensHolding: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}opens_holding'],
      ),
      recordedAtMicros: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}recorded_at_micros'],
      ),
      legacySyncKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}legacy_sync_key'],
      ),
      ledgerUpdatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}ledger_updated_at'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $TransactionsTable createAlias(String alias) {
    return $TransactionsTable(attachedDatabase, alias);
  }
}

class TransactionRow extends DataClass implements Insertable<TransactionRow> {
  final int id;
  final String? uuid;
  final int accountId;
  final int? holdingId;
  final int? cashSourceId;
  final int? cashTargetId;
  final String type;
  final double? quantity;
  final double? price;
  final double amount;
  final String currency;
  final DateTime occurredAt;
  final String? note;

  /// Whether the cash side of this transfer moved its invested amount
  /// (costPrice) together with the balance. Legacy transfers recorded
  /// before the fix have this false, so removal must not roll the cost back.
  final bool costMoved;

  /// The invested amount this flow actually moved on the cash side,
  /// recorded at write time so the history replay can undo exactly that
  /// number instead of guessing.
  ///
  /// The write side moves a *proportional* share of the principal
  /// ([movedCostOf]): a transfer drains `costPrice x amount / balance`, not
  /// the raw amount, so the account keeps its gain rate. The replay used to
  /// subtract the raw amount, which only agrees when the principal equals
  /// the balance or the account is fully drained; otherwise the replayed
  /// pre-flow principal came out off by the account's unrealized gain and
  /// every day before the flow shifted with it.
  ///
  /// Null on rows written before this column existed (and on rows that
  /// never moved a cost); the replay then keeps the legacy behaviour.
  final double? costMovedAmount;

  /// Cost basis of a sale whose proceeds leave the tracked portfolio.
  final double? externalSellPrincipal;

  /// True on the sell leg of an **internal** movement whose proceeds stay in
  /// the portfolio: a redemption funding another holding (「赎回购买」/「由 X
  /// 出资」) or a sell parked in a tracked cash holding (回款到现金). The money
  /// never leaves the portfolio, the cost basis travels with it (total cost
  /// conserved), and the row is therefore *not* a realization — it must not
  /// feed the realized-profit estimates, or the same gain is counted twice
  /// (once carried into the new position, once "realized").
  ///
  /// False (the default) for ordinary sells, including "回款不入账" ones,
  /// whose proceeds genuinely leave the tracker and do realize.
  final bool internalMove;

  /// Identifier shared by the two legs of a redemption-funded purchase.
  final String? redemptionGroup;

  /// Whether this flow establishes the position's historical start date.
  /// Null leaves older transactions eligible for legacy identification.
  final bool? opensHolding;

  /// Entry order independent of the editable date and randomized row ID.
  final int? recordedAtMicros;

  /// Original identity for a legacy transaction whose editable fields changed.
  final String? legacySyncKey;

  /// Actual ledger edit time when a restore gave the row a newer sync version.
  final DateTime? ledgerUpdatedAt;
  final DateTime updatedAt;
  const TransactionRow({
    required this.id,
    this.uuid,
    required this.accountId,
    this.holdingId,
    this.cashSourceId,
    this.cashTargetId,
    required this.type,
    this.quantity,
    this.price,
    required this.amount,
    required this.currency,
    required this.occurredAt,
    this.note,
    required this.costMoved,
    this.costMovedAmount,
    this.externalSellPrincipal,
    required this.internalMove,
    this.redemptionGroup,
    this.opensHolding,
    this.recordedAtMicros,
    this.legacySyncKey,
    this.ledgerUpdatedAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    if (!nullToAbsent || uuid != null) {
      map['uuid'] = Variable<String>(uuid);
    }
    map['account_id'] = Variable<int>(accountId);
    if (!nullToAbsent || holdingId != null) {
      map['holding_id'] = Variable<int>(holdingId);
    }
    if (!nullToAbsent || cashSourceId != null) {
      map['cash_source_id'] = Variable<int>(cashSourceId);
    }
    if (!nullToAbsent || cashTargetId != null) {
      map['cash_target_id'] = Variable<int>(cashTargetId);
    }
    map['type'] = Variable<String>(type);
    if (!nullToAbsent || quantity != null) {
      map['quantity'] = Variable<double>(quantity);
    }
    if (!nullToAbsent || price != null) {
      map['price'] = Variable<double>(price);
    }
    map['amount'] = Variable<double>(amount);
    map['currency'] = Variable<String>(currency);
    map['occurred_at'] = Variable<DateTime>(occurredAt);
    if (!nullToAbsent || note != null) {
      map['note'] = Variable<String>(note);
    }
    map['cost_moved'] = Variable<bool>(costMoved);
    if (!nullToAbsent || costMovedAmount != null) {
      map['cost_moved_amount'] = Variable<double>(costMovedAmount);
    }
    if (!nullToAbsent || externalSellPrincipal != null) {
      map['external_sell_principal'] = Variable<double>(externalSellPrincipal);
    }
    map['internal_move'] = Variable<bool>(internalMove);
    if (!nullToAbsent || redemptionGroup != null) {
      map['redemption_group'] = Variable<String>(redemptionGroup);
    }
    if (!nullToAbsent || opensHolding != null) {
      map['opens_holding'] = Variable<bool>(opensHolding);
    }
    if (!nullToAbsent || recordedAtMicros != null) {
      map['recorded_at_micros'] = Variable<int>(recordedAtMicros);
    }
    if (!nullToAbsent || legacySyncKey != null) {
      map['legacy_sync_key'] = Variable<String>(legacySyncKey);
    }
    if (!nullToAbsent || ledgerUpdatedAt != null) {
      map['ledger_updated_at'] = Variable<DateTime>(ledgerUpdatedAt);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  TransactionsCompanion toCompanion(bool nullToAbsent) {
    return TransactionsCompanion(
      id: Value(id),
      uuid: uuid == null && nullToAbsent ? const Value.absent() : Value(uuid),
      accountId: Value(accountId),
      holdingId: holdingId == null && nullToAbsent
          ? const Value.absent()
          : Value(holdingId),
      cashSourceId: cashSourceId == null && nullToAbsent
          ? const Value.absent()
          : Value(cashSourceId),
      cashTargetId: cashTargetId == null && nullToAbsent
          ? const Value.absent()
          : Value(cashTargetId),
      type: Value(type),
      quantity: quantity == null && nullToAbsent
          ? const Value.absent()
          : Value(quantity),
      price: price == null && nullToAbsent
          ? const Value.absent()
          : Value(price),
      amount: Value(amount),
      currency: Value(currency),
      occurredAt: Value(occurredAt),
      note: note == null && nullToAbsent ? const Value.absent() : Value(note),
      costMoved: Value(costMoved),
      costMovedAmount: costMovedAmount == null && nullToAbsent
          ? const Value.absent()
          : Value(costMovedAmount),
      externalSellPrincipal: externalSellPrincipal == null && nullToAbsent
          ? const Value.absent()
          : Value(externalSellPrincipal),
      internalMove: Value(internalMove),
      redemptionGroup: redemptionGroup == null && nullToAbsent
          ? const Value.absent()
          : Value(redemptionGroup),
      opensHolding: opensHolding == null && nullToAbsent
          ? const Value.absent()
          : Value(opensHolding),
      recordedAtMicros: recordedAtMicros == null && nullToAbsent
          ? const Value.absent()
          : Value(recordedAtMicros),
      legacySyncKey: legacySyncKey == null && nullToAbsent
          ? const Value.absent()
          : Value(legacySyncKey),
      ledgerUpdatedAt: ledgerUpdatedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(ledgerUpdatedAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory TransactionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TransactionRow(
      id: serializer.fromJson<int>(json['id']),
      uuid: serializer.fromJson<String?>(json['uuid']),
      accountId: serializer.fromJson<int>(json['accountId']),
      holdingId: serializer.fromJson<int?>(json['holdingId']),
      cashSourceId: serializer.fromJson<int?>(json['cashSourceId']),
      cashTargetId: serializer.fromJson<int?>(json['cashTargetId']),
      type: serializer.fromJson<String>(json['type']),
      quantity: serializer.fromJson<double?>(json['quantity']),
      price: serializer.fromJson<double?>(json['price']),
      amount: serializer.fromJson<double>(json['amount']),
      currency: serializer.fromJson<String>(json['currency']),
      occurredAt: serializer.fromJson<DateTime>(json['occurredAt']),
      note: serializer.fromJson<String?>(json['note']),
      costMoved: serializer.fromJson<bool>(json['costMoved']),
      costMovedAmount: serializer.fromJson<double?>(json['costMovedAmount']),
      externalSellPrincipal: serializer.fromJson<double?>(
        json['externalSellPrincipal'],
      ),
      internalMove: serializer.fromJson<bool>(json['internalMove']),
      redemptionGroup: serializer.fromJson<String?>(json['redemptionGroup']),
      opensHolding: serializer.fromJson<bool?>(json['opensHolding']),
      recordedAtMicros: serializer.fromJson<int?>(json['recordedAtMicros']),
      legacySyncKey: serializer.fromJson<String?>(json['legacySyncKey']),
      ledgerUpdatedAt: serializer.fromJson<DateTime?>(json['ledgerUpdatedAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'uuid': serializer.toJson<String?>(uuid),
      'accountId': serializer.toJson<int>(accountId),
      'holdingId': serializer.toJson<int?>(holdingId),
      'cashSourceId': serializer.toJson<int?>(cashSourceId),
      'cashTargetId': serializer.toJson<int?>(cashTargetId),
      'type': serializer.toJson<String>(type),
      'quantity': serializer.toJson<double?>(quantity),
      'price': serializer.toJson<double?>(price),
      'amount': serializer.toJson<double>(amount),
      'currency': serializer.toJson<String>(currency),
      'occurredAt': serializer.toJson<DateTime>(occurredAt),
      'note': serializer.toJson<String?>(note),
      'costMoved': serializer.toJson<bool>(costMoved),
      'costMovedAmount': serializer.toJson<double?>(costMovedAmount),
      'externalSellPrincipal': serializer.toJson<double?>(
        externalSellPrincipal,
      ),
      'internalMove': serializer.toJson<bool>(internalMove),
      'redemptionGroup': serializer.toJson<String?>(redemptionGroup),
      'opensHolding': serializer.toJson<bool?>(opensHolding),
      'recordedAtMicros': serializer.toJson<int?>(recordedAtMicros),
      'legacySyncKey': serializer.toJson<String?>(legacySyncKey),
      'ledgerUpdatedAt': serializer.toJson<DateTime?>(ledgerUpdatedAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  TransactionRow copyWith({
    int? id,
    Value<String?> uuid = const Value.absent(),
    int? accountId,
    Value<int?> holdingId = const Value.absent(),
    Value<int?> cashSourceId = const Value.absent(),
    Value<int?> cashTargetId = const Value.absent(),
    String? type,
    Value<double?> quantity = const Value.absent(),
    Value<double?> price = const Value.absent(),
    double? amount,
    String? currency,
    DateTime? occurredAt,
    Value<String?> note = const Value.absent(),
    bool? costMoved,
    Value<double?> costMovedAmount = const Value.absent(),
    Value<double?> externalSellPrincipal = const Value.absent(),
    bool? internalMove,
    Value<String?> redemptionGroup = const Value.absent(),
    Value<bool?> opensHolding = const Value.absent(),
    Value<int?> recordedAtMicros = const Value.absent(),
    Value<String?> legacySyncKey = const Value.absent(),
    Value<DateTime?> ledgerUpdatedAt = const Value.absent(),
    DateTime? updatedAt,
  }) => TransactionRow(
    id: id ?? this.id,
    uuid: uuid.present ? uuid.value : this.uuid,
    accountId: accountId ?? this.accountId,
    holdingId: holdingId.present ? holdingId.value : this.holdingId,
    cashSourceId: cashSourceId.present ? cashSourceId.value : this.cashSourceId,
    cashTargetId: cashTargetId.present ? cashTargetId.value : this.cashTargetId,
    type: type ?? this.type,
    quantity: quantity.present ? quantity.value : this.quantity,
    price: price.present ? price.value : this.price,
    amount: amount ?? this.amount,
    currency: currency ?? this.currency,
    occurredAt: occurredAt ?? this.occurredAt,
    note: note.present ? note.value : this.note,
    costMoved: costMoved ?? this.costMoved,
    costMovedAmount: costMovedAmount.present
        ? costMovedAmount.value
        : this.costMovedAmount,
    externalSellPrincipal: externalSellPrincipal.present
        ? externalSellPrincipal.value
        : this.externalSellPrincipal,
    internalMove: internalMove ?? this.internalMove,
    redemptionGroup: redemptionGroup.present
        ? redemptionGroup.value
        : this.redemptionGroup,
    opensHolding: opensHolding.present ? opensHolding.value : this.opensHolding,
    recordedAtMicros: recordedAtMicros.present
        ? recordedAtMicros.value
        : this.recordedAtMicros,
    legacySyncKey: legacySyncKey.present
        ? legacySyncKey.value
        : this.legacySyncKey,
    ledgerUpdatedAt: ledgerUpdatedAt.present
        ? ledgerUpdatedAt.value
        : this.ledgerUpdatedAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  TransactionRow copyWithCompanion(TransactionsCompanion data) {
    return TransactionRow(
      id: data.id.present ? data.id.value : this.id,
      uuid: data.uuid.present ? data.uuid.value : this.uuid,
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      holdingId: data.holdingId.present ? data.holdingId.value : this.holdingId,
      cashSourceId: data.cashSourceId.present
          ? data.cashSourceId.value
          : this.cashSourceId,
      cashTargetId: data.cashTargetId.present
          ? data.cashTargetId.value
          : this.cashTargetId,
      type: data.type.present ? data.type.value : this.type,
      quantity: data.quantity.present ? data.quantity.value : this.quantity,
      price: data.price.present ? data.price.value : this.price,
      amount: data.amount.present ? data.amount.value : this.amount,
      currency: data.currency.present ? data.currency.value : this.currency,
      occurredAt: data.occurredAt.present
          ? data.occurredAt.value
          : this.occurredAt,
      note: data.note.present ? data.note.value : this.note,
      costMoved: data.costMoved.present ? data.costMoved.value : this.costMoved,
      costMovedAmount: data.costMovedAmount.present
          ? data.costMovedAmount.value
          : this.costMovedAmount,
      externalSellPrincipal: data.externalSellPrincipal.present
          ? data.externalSellPrincipal.value
          : this.externalSellPrincipal,
      internalMove: data.internalMove.present
          ? data.internalMove.value
          : this.internalMove,
      redemptionGroup: data.redemptionGroup.present
          ? data.redemptionGroup.value
          : this.redemptionGroup,
      opensHolding: data.opensHolding.present
          ? data.opensHolding.value
          : this.opensHolding,
      recordedAtMicros: data.recordedAtMicros.present
          ? data.recordedAtMicros.value
          : this.recordedAtMicros,
      legacySyncKey: data.legacySyncKey.present
          ? data.legacySyncKey.value
          : this.legacySyncKey,
      ledgerUpdatedAt: data.ledgerUpdatedAt.present
          ? data.ledgerUpdatedAt.value
          : this.ledgerUpdatedAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TransactionRow(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('accountId: $accountId, ')
          ..write('holdingId: $holdingId, ')
          ..write('cashSourceId: $cashSourceId, ')
          ..write('cashTargetId: $cashTargetId, ')
          ..write('type: $type, ')
          ..write('quantity: $quantity, ')
          ..write('price: $price, ')
          ..write('amount: $amount, ')
          ..write('currency: $currency, ')
          ..write('occurredAt: $occurredAt, ')
          ..write('note: $note, ')
          ..write('costMoved: $costMoved, ')
          ..write('costMovedAmount: $costMovedAmount, ')
          ..write('externalSellPrincipal: $externalSellPrincipal, ')
          ..write('internalMove: $internalMove, ')
          ..write('redemptionGroup: $redemptionGroup, ')
          ..write('opensHolding: $opensHolding, ')
          ..write('recordedAtMicros: $recordedAtMicros, ')
          ..write('legacySyncKey: $legacySyncKey, ')
          ..write('ledgerUpdatedAt: $ledgerUpdatedAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    uuid,
    accountId,
    holdingId,
    cashSourceId,
    cashTargetId,
    type,
    quantity,
    price,
    amount,
    currency,
    occurredAt,
    note,
    costMoved,
    costMovedAmount,
    externalSellPrincipal,
    internalMove,
    redemptionGroup,
    opensHolding,
    recordedAtMicros,
    legacySyncKey,
    ledgerUpdatedAt,
    updatedAt,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TransactionRow &&
          other.id == this.id &&
          other.uuid == this.uuid &&
          other.accountId == this.accountId &&
          other.holdingId == this.holdingId &&
          other.cashSourceId == this.cashSourceId &&
          other.cashTargetId == this.cashTargetId &&
          other.type == this.type &&
          other.quantity == this.quantity &&
          other.price == this.price &&
          other.amount == this.amount &&
          other.currency == this.currency &&
          other.occurredAt == this.occurredAt &&
          other.note == this.note &&
          other.costMoved == this.costMoved &&
          other.costMovedAmount == this.costMovedAmount &&
          other.externalSellPrincipal == this.externalSellPrincipal &&
          other.internalMove == this.internalMove &&
          other.redemptionGroup == this.redemptionGroup &&
          other.opensHolding == this.opensHolding &&
          other.recordedAtMicros == this.recordedAtMicros &&
          other.legacySyncKey == this.legacySyncKey &&
          other.ledgerUpdatedAt == this.ledgerUpdatedAt &&
          other.updatedAt == this.updatedAt);
}

class TransactionsCompanion extends UpdateCompanion<TransactionRow> {
  final Value<int> id;
  final Value<String?> uuid;
  final Value<int> accountId;
  final Value<int?> holdingId;
  final Value<int?> cashSourceId;
  final Value<int?> cashTargetId;
  final Value<String> type;
  final Value<double?> quantity;
  final Value<double?> price;
  final Value<double> amount;
  final Value<String> currency;
  final Value<DateTime> occurredAt;
  final Value<String?> note;
  final Value<bool> costMoved;
  final Value<double?> costMovedAmount;
  final Value<double?> externalSellPrincipal;
  final Value<bool> internalMove;
  final Value<String?> redemptionGroup;
  final Value<bool?> opensHolding;
  final Value<int?> recordedAtMicros;
  final Value<String?> legacySyncKey;
  final Value<DateTime?> ledgerUpdatedAt;
  final Value<DateTime> updatedAt;
  const TransactionsCompanion({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    this.accountId = const Value.absent(),
    this.holdingId = const Value.absent(),
    this.cashSourceId = const Value.absent(),
    this.cashTargetId = const Value.absent(),
    this.type = const Value.absent(),
    this.quantity = const Value.absent(),
    this.price = const Value.absent(),
    this.amount = const Value.absent(),
    this.currency = const Value.absent(),
    this.occurredAt = const Value.absent(),
    this.note = const Value.absent(),
    this.costMoved = const Value.absent(),
    this.costMovedAmount = const Value.absent(),
    this.externalSellPrincipal = const Value.absent(),
    this.internalMove = const Value.absent(),
    this.redemptionGroup = const Value.absent(),
    this.opensHolding = const Value.absent(),
    this.recordedAtMicros = const Value.absent(),
    this.legacySyncKey = const Value.absent(),
    this.ledgerUpdatedAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
  });
  TransactionsCompanion.insert({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    required int accountId,
    this.holdingId = const Value.absent(),
    this.cashSourceId = const Value.absent(),
    this.cashTargetId = const Value.absent(),
    required String type,
    this.quantity = const Value.absent(),
    this.price = const Value.absent(),
    required double amount,
    this.currency = const Value.absent(),
    required DateTime occurredAt,
    this.note = const Value.absent(),
    this.costMoved = const Value.absent(),
    this.costMovedAmount = const Value.absent(),
    this.externalSellPrincipal = const Value.absent(),
    this.internalMove = const Value.absent(),
    this.redemptionGroup = const Value.absent(),
    this.opensHolding = const Value.absent(),
    this.recordedAtMicros = const Value.absent(),
    this.legacySyncKey = const Value.absent(),
    this.ledgerUpdatedAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
  }) : accountId = Value(accountId),
       type = Value(type),
       amount = Value(amount),
       occurredAt = Value(occurredAt);
  static Insertable<TransactionRow> custom({
    Expression<int>? id,
    Expression<String>? uuid,
    Expression<int>? accountId,
    Expression<int>? holdingId,
    Expression<int>? cashSourceId,
    Expression<int>? cashTargetId,
    Expression<String>? type,
    Expression<double>? quantity,
    Expression<double>? price,
    Expression<double>? amount,
    Expression<String>? currency,
    Expression<DateTime>? occurredAt,
    Expression<String>? note,
    Expression<bool>? costMoved,
    Expression<double>? costMovedAmount,
    Expression<double>? externalSellPrincipal,
    Expression<bool>? internalMove,
    Expression<String>? redemptionGroup,
    Expression<bool>? opensHolding,
    Expression<int>? recordedAtMicros,
    Expression<String>? legacySyncKey,
    Expression<DateTime>? ledgerUpdatedAt,
    Expression<DateTime>? updatedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (uuid != null) 'uuid': uuid,
      if (accountId != null) 'account_id': accountId,
      if (holdingId != null) 'holding_id': holdingId,
      if (cashSourceId != null) 'cash_source_id': cashSourceId,
      if (cashTargetId != null) 'cash_target_id': cashTargetId,
      if (type != null) 'type': type,
      if (quantity != null) 'quantity': quantity,
      if (price != null) 'price': price,
      if (amount != null) 'amount': amount,
      if (currency != null) 'currency': currency,
      if (occurredAt != null) 'occurred_at': occurredAt,
      if (note != null) 'note': note,
      if (costMoved != null) 'cost_moved': costMoved,
      if (costMovedAmount != null) 'cost_moved_amount': costMovedAmount,
      if (externalSellPrincipal != null)
        'external_sell_principal': externalSellPrincipal,
      if (internalMove != null) 'internal_move': internalMove,
      if (redemptionGroup != null) 'redemption_group': redemptionGroup,
      if (opensHolding != null) 'opens_holding': opensHolding,
      if (recordedAtMicros != null) 'recorded_at_micros': recordedAtMicros,
      if (legacySyncKey != null) 'legacy_sync_key': legacySyncKey,
      if (ledgerUpdatedAt != null) 'ledger_updated_at': ledgerUpdatedAt,
      if (updatedAt != null) 'updated_at': updatedAt,
    });
  }

  TransactionsCompanion copyWith({
    Value<int>? id,
    Value<String?>? uuid,
    Value<int>? accountId,
    Value<int?>? holdingId,
    Value<int?>? cashSourceId,
    Value<int?>? cashTargetId,
    Value<String>? type,
    Value<double?>? quantity,
    Value<double?>? price,
    Value<double>? amount,
    Value<String>? currency,
    Value<DateTime>? occurredAt,
    Value<String?>? note,
    Value<bool>? costMoved,
    Value<double?>? costMovedAmount,
    Value<double?>? externalSellPrincipal,
    Value<bool>? internalMove,
    Value<String?>? redemptionGroup,
    Value<bool?>? opensHolding,
    Value<int?>? recordedAtMicros,
    Value<String?>? legacySyncKey,
    Value<DateTime?>? ledgerUpdatedAt,
    Value<DateTime>? updatedAt,
  }) {
    return TransactionsCompanion(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      accountId: accountId ?? this.accountId,
      holdingId: holdingId ?? this.holdingId,
      cashSourceId: cashSourceId ?? this.cashSourceId,
      cashTargetId: cashTargetId ?? this.cashTargetId,
      type: type ?? this.type,
      quantity: quantity ?? this.quantity,
      price: price ?? this.price,
      amount: amount ?? this.amount,
      currency: currency ?? this.currency,
      occurredAt: occurredAt ?? this.occurredAt,
      note: note ?? this.note,
      costMoved: costMoved ?? this.costMoved,
      costMovedAmount: costMovedAmount ?? this.costMovedAmount,
      externalSellPrincipal:
          externalSellPrincipal ?? this.externalSellPrincipal,
      internalMove: internalMove ?? this.internalMove,
      redemptionGroup: redemptionGroup ?? this.redemptionGroup,
      opensHolding: opensHolding ?? this.opensHolding,
      recordedAtMicros: recordedAtMicros ?? this.recordedAtMicros,
      legacySyncKey: legacySyncKey ?? this.legacySyncKey,
      ledgerUpdatedAt: ledgerUpdatedAt ?? this.ledgerUpdatedAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (uuid.present) {
      map['uuid'] = Variable<String>(uuid.value);
    }
    if (accountId.present) {
      map['account_id'] = Variable<int>(accountId.value);
    }
    if (holdingId.present) {
      map['holding_id'] = Variable<int>(holdingId.value);
    }
    if (cashSourceId.present) {
      map['cash_source_id'] = Variable<int>(cashSourceId.value);
    }
    if (cashTargetId.present) {
      map['cash_target_id'] = Variable<int>(cashTargetId.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (quantity.present) {
      map['quantity'] = Variable<double>(quantity.value);
    }
    if (price.present) {
      map['price'] = Variable<double>(price.value);
    }
    if (amount.present) {
      map['amount'] = Variable<double>(amount.value);
    }
    if (currency.present) {
      map['currency'] = Variable<String>(currency.value);
    }
    if (occurredAt.present) {
      map['occurred_at'] = Variable<DateTime>(occurredAt.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (costMoved.present) {
      map['cost_moved'] = Variable<bool>(costMoved.value);
    }
    if (costMovedAmount.present) {
      map['cost_moved_amount'] = Variable<double>(costMovedAmount.value);
    }
    if (externalSellPrincipal.present) {
      map['external_sell_principal'] = Variable<double>(
        externalSellPrincipal.value,
      );
    }
    if (internalMove.present) {
      map['internal_move'] = Variable<bool>(internalMove.value);
    }
    if (redemptionGroup.present) {
      map['redemption_group'] = Variable<String>(redemptionGroup.value);
    }
    if (opensHolding.present) {
      map['opens_holding'] = Variable<bool>(opensHolding.value);
    }
    if (recordedAtMicros.present) {
      map['recorded_at_micros'] = Variable<int>(recordedAtMicros.value);
    }
    if (legacySyncKey.present) {
      map['legacy_sync_key'] = Variable<String>(legacySyncKey.value);
    }
    if (ledgerUpdatedAt.present) {
      map['ledger_updated_at'] = Variable<DateTime>(ledgerUpdatedAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TransactionsCompanion(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('accountId: $accountId, ')
          ..write('holdingId: $holdingId, ')
          ..write('cashSourceId: $cashSourceId, ')
          ..write('cashTargetId: $cashTargetId, ')
          ..write('type: $type, ')
          ..write('quantity: $quantity, ')
          ..write('price: $price, ')
          ..write('amount: $amount, ')
          ..write('currency: $currency, ')
          ..write('occurredAt: $occurredAt, ')
          ..write('note: $note, ')
          ..write('costMoved: $costMoved, ')
          ..write('costMovedAmount: $costMovedAmount, ')
          ..write('externalSellPrincipal: $externalSellPrincipal, ')
          ..write('internalMove: $internalMove, ')
          ..write('redemptionGroup: $redemptionGroup, ')
          ..write('opensHolding: $opensHolding, ')
          ..write('recordedAtMicros: $recordedAtMicros, ')
          ..write('legacySyncKey: $legacySyncKey, ')
          ..write('ledgerUpdatedAt: $ledgerUpdatedAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }
}

class $PriceCacheTable extends PriceCache
    with TableInfo<$PriceCacheTable, PriceCacheRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PriceCacheTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _symbolMeta = const VerificationMeta('symbol');
  @override
  late final GeneratedColumn<String> symbol = GeneratedColumn<String>(
    'symbol',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _priceMeta = const VerificationMeta('price');
  @override
  late final GeneratedColumn<double> price = GeneratedColumn<double>(
    'price',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _currencyMeta = const VerificationMeta(
    'currency',
  );
  @override
  late final GeneratedColumn<String> currency = GeneratedColumn<String>(
    'currency',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('CNY'),
  );
  static const VerificationMeta _prevCloseMeta = const VerificationMeta(
    'prevClose',
  );
  @override
  late final GeneratedColumn<double> prevClose = GeneratedColumn<double>(
    'prev_close',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _changeMeta = const VerificationMeta('change');
  @override
  late final GeneratedColumn<double> change = GeneratedColumn<double>(
    'change',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _changePctMeta = const VerificationMeta(
    'changePct',
  );
  @override
  late final GeneratedColumn<double> changePct = GeneratedColumn<double>(
    'change_pct',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta(
    'fetchedAt',
  );
  @override
  late final GeneratedColumn<DateTime> fetchedAt = GeneratedColumn<DateTime>(
    'fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _quoteDateMeta = const VerificationMeta(
    'quoteDate',
  );
  @override
  late final GeneratedColumn<String> quoteDate = GeneratedColumn<String>(
    'quote_date',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    symbol,
    source,
    name,
    price,
    currency,
    prevClose,
    change,
    changePct,
    fetchedAt,
    quoteDate,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'price_cache';
  @override
  VerificationContext validateIntegrity(
    Insertable<PriceCacheRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('symbol')) {
      context.handle(
        _symbolMeta,
        symbol.isAcceptableOrUnknown(data['symbol']!, _symbolMeta),
      );
    } else if (isInserting) {
      context.missing(_symbolMeta);
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    }
    if (data.containsKey('price')) {
      context.handle(
        _priceMeta,
        price.isAcceptableOrUnknown(data['price']!, _priceMeta),
      );
    } else if (isInserting) {
      context.missing(_priceMeta);
    }
    if (data.containsKey('currency')) {
      context.handle(
        _currencyMeta,
        currency.isAcceptableOrUnknown(data['currency']!, _currencyMeta),
      );
    }
    if (data.containsKey('prev_close')) {
      context.handle(
        _prevCloseMeta,
        prevClose.isAcceptableOrUnknown(data['prev_close']!, _prevCloseMeta),
      );
    }
    if (data.containsKey('change')) {
      context.handle(
        _changeMeta,
        change.isAcceptableOrUnknown(data['change']!, _changeMeta),
      );
    }
    if (data.containsKey('change_pct')) {
      context.handle(
        _changePctMeta,
        changePct.isAcceptableOrUnknown(data['change_pct']!, _changePctMeta),
      );
    }
    if (data.containsKey('fetched_at')) {
      context.handle(
        _fetchedAtMeta,
        fetchedAt.isAcceptableOrUnknown(data['fetched_at']!, _fetchedAtMeta),
      );
    }
    if (data.containsKey('quote_date')) {
      context.handle(
        _quoteDateMeta,
        quoteDate.isAcceptableOrUnknown(data['quote_date']!, _quoteDateMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {symbol};
  @override
  PriceCacheRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PriceCacheRow(
      symbol: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}symbol'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      price: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}price'],
      )!,
      currency: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}currency'],
      )!,
      prevClose: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}prev_close'],
      ),
      change: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}change'],
      ),
      changePct: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}change_pct'],
      ),
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}fetched_at'],
      )!,
      quoteDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}quote_date'],
      ),
    );
  }

  @override
  $PriceCacheTable createAlias(String alias) {
    return $PriceCacheTable(attachedDatabase, alias);
  }
}

class PriceCacheRow extends DataClass implements Insertable<PriceCacheRow> {
  final String symbol;
  final String source;
  final String name;
  final double price;
  final String currency;
  final double? prevClose;
  final double? change;
  final double? changePct;
  final DateTime fetchedAt;
  final String? quoteDate;
  const PriceCacheRow({
    required this.symbol,
    required this.source,
    required this.name,
    required this.price,
    required this.currency,
    this.prevClose,
    this.change,
    this.changePct,
    required this.fetchedAt,
    this.quoteDate,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['symbol'] = Variable<String>(symbol);
    map['source'] = Variable<String>(source);
    map['name'] = Variable<String>(name);
    map['price'] = Variable<double>(price);
    map['currency'] = Variable<String>(currency);
    if (!nullToAbsent || prevClose != null) {
      map['prev_close'] = Variable<double>(prevClose);
    }
    if (!nullToAbsent || change != null) {
      map['change'] = Variable<double>(change);
    }
    if (!nullToAbsent || changePct != null) {
      map['change_pct'] = Variable<double>(changePct);
    }
    map['fetched_at'] = Variable<DateTime>(fetchedAt);
    if (!nullToAbsent || quoteDate != null) {
      map['quote_date'] = Variable<String>(quoteDate);
    }
    return map;
  }

  PriceCacheCompanion toCompanion(bool nullToAbsent) {
    return PriceCacheCompanion(
      symbol: Value(symbol),
      source: Value(source),
      name: Value(name),
      price: Value(price),
      currency: Value(currency),
      prevClose: prevClose == null && nullToAbsent
          ? const Value.absent()
          : Value(prevClose),
      change: change == null && nullToAbsent
          ? const Value.absent()
          : Value(change),
      changePct: changePct == null && nullToAbsent
          ? const Value.absent()
          : Value(changePct),
      fetchedAt: Value(fetchedAt),
      quoteDate: quoteDate == null && nullToAbsent
          ? const Value.absent()
          : Value(quoteDate),
    );
  }

  factory PriceCacheRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PriceCacheRow(
      symbol: serializer.fromJson<String>(json['symbol']),
      source: serializer.fromJson<String>(json['source']),
      name: serializer.fromJson<String>(json['name']),
      price: serializer.fromJson<double>(json['price']),
      currency: serializer.fromJson<String>(json['currency']),
      prevClose: serializer.fromJson<double?>(json['prevClose']),
      change: serializer.fromJson<double?>(json['change']),
      changePct: serializer.fromJson<double?>(json['changePct']),
      fetchedAt: serializer.fromJson<DateTime>(json['fetchedAt']),
      quoteDate: serializer.fromJson<String?>(json['quoteDate']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'symbol': serializer.toJson<String>(symbol),
      'source': serializer.toJson<String>(source),
      'name': serializer.toJson<String>(name),
      'price': serializer.toJson<double>(price),
      'currency': serializer.toJson<String>(currency),
      'prevClose': serializer.toJson<double?>(prevClose),
      'change': serializer.toJson<double?>(change),
      'changePct': serializer.toJson<double?>(changePct),
      'fetchedAt': serializer.toJson<DateTime>(fetchedAt),
      'quoteDate': serializer.toJson<String?>(quoteDate),
    };
  }

  PriceCacheRow copyWith({
    String? symbol,
    String? source,
    String? name,
    double? price,
    String? currency,
    Value<double?> prevClose = const Value.absent(),
    Value<double?> change = const Value.absent(),
    Value<double?> changePct = const Value.absent(),
    DateTime? fetchedAt,
    Value<String?> quoteDate = const Value.absent(),
  }) => PriceCacheRow(
    symbol: symbol ?? this.symbol,
    source: source ?? this.source,
    name: name ?? this.name,
    price: price ?? this.price,
    currency: currency ?? this.currency,
    prevClose: prevClose.present ? prevClose.value : this.prevClose,
    change: change.present ? change.value : this.change,
    changePct: changePct.present ? changePct.value : this.changePct,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    quoteDate: quoteDate.present ? quoteDate.value : this.quoteDate,
  );
  PriceCacheRow copyWithCompanion(PriceCacheCompanion data) {
    return PriceCacheRow(
      symbol: data.symbol.present ? data.symbol.value : this.symbol,
      source: data.source.present ? data.source.value : this.source,
      name: data.name.present ? data.name.value : this.name,
      price: data.price.present ? data.price.value : this.price,
      currency: data.currency.present ? data.currency.value : this.currency,
      prevClose: data.prevClose.present ? data.prevClose.value : this.prevClose,
      change: data.change.present ? data.change.value : this.change,
      changePct: data.changePct.present ? data.changePct.value : this.changePct,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
      quoteDate: data.quoteDate.present ? data.quoteDate.value : this.quoteDate,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PriceCacheRow(')
          ..write('symbol: $symbol, ')
          ..write('source: $source, ')
          ..write('name: $name, ')
          ..write('price: $price, ')
          ..write('currency: $currency, ')
          ..write('prevClose: $prevClose, ')
          ..write('change: $change, ')
          ..write('changePct: $changePct, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('quoteDate: $quoteDate')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    symbol,
    source,
    name,
    price,
    currency,
    prevClose,
    change,
    changePct,
    fetchedAt,
    quoteDate,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PriceCacheRow &&
          other.symbol == this.symbol &&
          other.source == this.source &&
          other.name == this.name &&
          other.price == this.price &&
          other.currency == this.currency &&
          other.prevClose == this.prevClose &&
          other.change == this.change &&
          other.changePct == this.changePct &&
          other.fetchedAt == this.fetchedAt &&
          other.quoteDate == this.quoteDate);
}

class PriceCacheCompanion extends UpdateCompanion<PriceCacheRow> {
  final Value<String> symbol;
  final Value<String> source;
  final Value<String> name;
  final Value<double> price;
  final Value<String> currency;
  final Value<double?> prevClose;
  final Value<double?> change;
  final Value<double?> changePct;
  final Value<DateTime> fetchedAt;
  final Value<String?> quoteDate;
  final Value<int> rowid;
  const PriceCacheCompanion({
    this.symbol = const Value.absent(),
    this.source = const Value.absent(),
    this.name = const Value.absent(),
    this.price = const Value.absent(),
    this.currency = const Value.absent(),
    this.prevClose = const Value.absent(),
    this.change = const Value.absent(),
    this.changePct = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.quoteDate = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PriceCacheCompanion.insert({
    required String symbol,
    required String source,
    this.name = const Value.absent(),
    required double price,
    this.currency = const Value.absent(),
    this.prevClose = const Value.absent(),
    this.change = const Value.absent(),
    this.changePct = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.quoteDate = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : symbol = Value(symbol),
       source = Value(source),
       price = Value(price);
  static Insertable<PriceCacheRow> custom({
    Expression<String>? symbol,
    Expression<String>? source,
    Expression<String>? name,
    Expression<double>? price,
    Expression<String>? currency,
    Expression<double>? prevClose,
    Expression<double>? change,
    Expression<double>? changePct,
    Expression<DateTime>? fetchedAt,
    Expression<String>? quoteDate,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (symbol != null) 'symbol': symbol,
      if (source != null) 'source': source,
      if (name != null) 'name': name,
      if (price != null) 'price': price,
      if (currency != null) 'currency': currency,
      if (prevClose != null) 'prev_close': prevClose,
      if (change != null) 'change': change,
      if (changePct != null) 'change_pct': changePct,
      if (fetchedAt != null) 'fetched_at': fetchedAt,
      if (quoteDate != null) 'quote_date': quoteDate,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PriceCacheCompanion copyWith({
    Value<String>? symbol,
    Value<String>? source,
    Value<String>? name,
    Value<double>? price,
    Value<String>? currency,
    Value<double?>? prevClose,
    Value<double?>? change,
    Value<double?>? changePct,
    Value<DateTime>? fetchedAt,
    Value<String?>? quoteDate,
    Value<int>? rowid,
  }) {
    return PriceCacheCompanion(
      symbol: symbol ?? this.symbol,
      source: source ?? this.source,
      name: name ?? this.name,
      price: price ?? this.price,
      currency: currency ?? this.currency,
      prevClose: prevClose ?? this.prevClose,
      change: change ?? this.change,
      changePct: changePct ?? this.changePct,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      quoteDate: quoteDate ?? this.quoteDate,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (symbol.present) {
      map['symbol'] = Variable<String>(symbol.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (price.present) {
      map['price'] = Variable<double>(price.value);
    }
    if (currency.present) {
      map['currency'] = Variable<String>(currency.value);
    }
    if (prevClose.present) {
      map['prev_close'] = Variable<double>(prevClose.value);
    }
    if (change.present) {
      map['change'] = Variable<double>(change.value);
    }
    if (changePct.present) {
      map['change_pct'] = Variable<double>(changePct.value);
    }
    if (fetchedAt.present) {
      map['fetched_at'] = Variable<DateTime>(fetchedAt.value);
    }
    if (quoteDate.present) {
      map['quote_date'] = Variable<String>(quoteDate.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PriceCacheCompanion(')
          ..write('symbol: $symbol, ')
          ..write('source: $source, ')
          ..write('name: $name, ')
          ..write('price: $price, ')
          ..write('currency: $currency, ')
          ..write('prevClose: $prevClose, ')
          ..write('change: $change, ')
          ..write('changePct: $changePct, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('quoteDate: $quoteDate, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PriceHistoryTable extends PriceHistory
    with TableInfo<$PriceHistoryTable, PriceHistoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PriceHistoryTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _symbolMeta = const VerificationMeta('symbol');
  @override
  late final GeneratedColumn<String> symbol = GeneratedColumn<String>(
    'symbol',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dateMeta = const VerificationMeta('date');
  @override
  late final GeneratedColumn<String> date = GeneratedColumn<String>(
    'date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _closeMeta = const VerificationMeta('close');
  @override
  late final GeneratedColumn<double> close = GeneratedColumn<double>(
    'close',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta(
    'fetchedAt',
  );
  @override
  late final GeneratedColumn<DateTime> fetchedAt = GeneratedColumn<DateTime>(
    'fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    source,
    symbol,
    date,
    close,
    fetchedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'price_history';
  @override
  VerificationContext validateIntegrity(
    Insertable<PriceHistoryRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    if (data.containsKey('symbol')) {
      context.handle(
        _symbolMeta,
        symbol.isAcceptableOrUnknown(data['symbol']!, _symbolMeta),
      );
    } else if (isInserting) {
      context.missing(_symbolMeta);
    }
    if (data.containsKey('date')) {
      context.handle(
        _dateMeta,
        date.isAcceptableOrUnknown(data['date']!, _dateMeta),
      );
    } else if (isInserting) {
      context.missing(_dateMeta);
    }
    if (data.containsKey('close')) {
      context.handle(
        _closeMeta,
        close.isAcceptableOrUnknown(data['close']!, _closeMeta),
      );
    } else if (isInserting) {
      context.missing(_closeMeta);
    }
    if (data.containsKey('fetched_at')) {
      context.handle(
        _fetchedAtMeta,
        fetchedAt.isAcceptableOrUnknown(data['fetched_at']!, _fetchedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {source, symbol, date};
  @override
  PriceHistoryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PriceHistoryRow(
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      symbol: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}symbol'],
      )!,
      date: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}date'],
      )!,
      close: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}close'],
      )!,
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}fetched_at'],
      )!,
    );
  }

  @override
  $PriceHistoryTable createAlias(String alias) {
    return $PriceHistoryTable(attachedDatabase, alias);
  }
}

class PriceHistoryRow extends DataClass implements Insertable<PriceHistoryRow> {
  final String source;
  final String symbol;
  final String date;
  final double close;
  final DateTime fetchedAt;
  const PriceHistoryRow({
    required this.source,
    required this.symbol,
    required this.date,
    required this.close,
    required this.fetchedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['source'] = Variable<String>(source);
    map['symbol'] = Variable<String>(symbol);
    map['date'] = Variable<String>(date);
    map['close'] = Variable<double>(close);
    map['fetched_at'] = Variable<DateTime>(fetchedAt);
    return map;
  }

  PriceHistoryCompanion toCompanion(bool nullToAbsent) {
    return PriceHistoryCompanion(
      source: Value(source),
      symbol: Value(symbol),
      date: Value(date),
      close: Value(close),
      fetchedAt: Value(fetchedAt),
    );
  }

  factory PriceHistoryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PriceHistoryRow(
      source: serializer.fromJson<String>(json['source']),
      symbol: serializer.fromJson<String>(json['symbol']),
      date: serializer.fromJson<String>(json['date']),
      close: serializer.fromJson<double>(json['close']),
      fetchedAt: serializer.fromJson<DateTime>(json['fetchedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'source': serializer.toJson<String>(source),
      'symbol': serializer.toJson<String>(symbol),
      'date': serializer.toJson<String>(date),
      'close': serializer.toJson<double>(close),
      'fetchedAt': serializer.toJson<DateTime>(fetchedAt),
    };
  }

  PriceHistoryRow copyWith({
    String? source,
    String? symbol,
    String? date,
    double? close,
    DateTime? fetchedAt,
  }) => PriceHistoryRow(
    source: source ?? this.source,
    symbol: symbol ?? this.symbol,
    date: date ?? this.date,
    close: close ?? this.close,
    fetchedAt: fetchedAt ?? this.fetchedAt,
  );
  PriceHistoryRow copyWithCompanion(PriceHistoryCompanion data) {
    return PriceHistoryRow(
      source: data.source.present ? data.source.value : this.source,
      symbol: data.symbol.present ? data.symbol.value : this.symbol,
      date: data.date.present ? data.date.value : this.date,
      close: data.close.present ? data.close.value : this.close,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PriceHistoryRow(')
          ..write('source: $source, ')
          ..write('symbol: $symbol, ')
          ..write('date: $date, ')
          ..write('close: $close, ')
          ..write('fetchedAt: $fetchedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(source, symbol, date, close, fetchedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PriceHistoryRow &&
          other.source == this.source &&
          other.symbol == this.symbol &&
          other.date == this.date &&
          other.close == this.close &&
          other.fetchedAt == this.fetchedAt);
}

class PriceHistoryCompanion extends UpdateCompanion<PriceHistoryRow> {
  final Value<String> source;
  final Value<String> symbol;
  final Value<String> date;
  final Value<double> close;
  final Value<DateTime> fetchedAt;
  final Value<int> rowid;
  const PriceHistoryCompanion({
    this.source = const Value.absent(),
    this.symbol = const Value.absent(),
    this.date = const Value.absent(),
    this.close = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PriceHistoryCompanion.insert({
    required String source,
    required String symbol,
    required String date,
    required double close,
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : source = Value(source),
       symbol = Value(symbol),
       date = Value(date),
       close = Value(close);
  static Insertable<PriceHistoryRow> custom({
    Expression<String>? source,
    Expression<String>? symbol,
    Expression<String>? date,
    Expression<double>? close,
    Expression<DateTime>? fetchedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (source != null) 'source': source,
      if (symbol != null) 'symbol': symbol,
      if (date != null) 'date': date,
      if (close != null) 'close': close,
      if (fetchedAt != null) 'fetched_at': fetchedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PriceHistoryCompanion copyWith({
    Value<String>? source,
    Value<String>? symbol,
    Value<String>? date,
    Value<double>? close,
    Value<DateTime>? fetchedAt,
    Value<int>? rowid,
  }) {
    return PriceHistoryCompanion(
      source: source ?? this.source,
      symbol: symbol ?? this.symbol,
      date: date ?? this.date,
      close: close ?? this.close,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (symbol.present) {
      map['symbol'] = Variable<String>(symbol.value);
    }
    if (date.present) {
      map['date'] = Variable<String>(date.value);
    }
    if (close.present) {
      map['close'] = Variable<double>(close.value);
    }
    if (fetchedAt.present) {
      map['fetched_at'] = Variable<DateTime>(fetchedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PriceHistoryCompanion(')
          ..write('source: $source, ')
          ..write('symbol: $symbol, ')
          ..write('date: $date, ')
          ..write('close: $close, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $FxHistoryTable extends FxHistory
    with TableInfo<$FxHistoryTable, FxHistoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FxHistoryTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _currencyMeta = const VerificationMeta(
    'currency',
  );
  @override
  late final GeneratedColumn<String> currency = GeneratedColumn<String>(
    'currency',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dateMeta = const VerificationMeta('date');
  @override
  late final GeneratedColumn<String> date = GeneratedColumn<String>(
    'date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _cnyRateMeta = const VerificationMeta(
    'cnyRate',
  );
  @override
  late final GeneratedColumn<double> cnyRate = GeneratedColumn<double>(
    'cny_rate',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta(
    'fetchedAt',
  );
  @override
  late final GeneratedColumn<DateTime> fetchedAt = GeneratedColumn<DateTime>(
    'fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [currency, date, cnyRate, fetchedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'fx_history';
  @override
  VerificationContext validateIntegrity(
    Insertable<FxHistoryRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('currency')) {
      context.handle(
        _currencyMeta,
        currency.isAcceptableOrUnknown(data['currency']!, _currencyMeta),
      );
    } else if (isInserting) {
      context.missing(_currencyMeta);
    }
    if (data.containsKey('date')) {
      context.handle(
        _dateMeta,
        date.isAcceptableOrUnknown(data['date']!, _dateMeta),
      );
    } else if (isInserting) {
      context.missing(_dateMeta);
    }
    if (data.containsKey('cny_rate')) {
      context.handle(
        _cnyRateMeta,
        cnyRate.isAcceptableOrUnknown(data['cny_rate']!, _cnyRateMeta),
      );
    } else if (isInserting) {
      context.missing(_cnyRateMeta);
    }
    if (data.containsKey('fetched_at')) {
      context.handle(
        _fetchedAtMeta,
        fetchedAt.isAcceptableOrUnknown(data['fetched_at']!, _fetchedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {currency, date};
  @override
  FxHistoryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FxHistoryRow(
      currency: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}currency'],
      )!,
      date: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}date'],
      )!,
      cnyRate: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}cny_rate'],
      )!,
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}fetched_at'],
      )!,
    );
  }

  @override
  $FxHistoryTable createAlias(String alias) {
    return $FxHistoryTable(attachedDatabase, alias);
  }
}

class FxHistoryRow extends DataClass implements Insertable<FxHistoryRow> {
  final String currency;
  final String date;
  final double cnyRate;
  final DateTime fetchedAt;
  const FxHistoryRow({
    required this.currency,
    required this.date,
    required this.cnyRate,
    required this.fetchedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['currency'] = Variable<String>(currency);
    map['date'] = Variable<String>(date);
    map['cny_rate'] = Variable<double>(cnyRate);
    map['fetched_at'] = Variable<DateTime>(fetchedAt);
    return map;
  }

  FxHistoryCompanion toCompanion(bool nullToAbsent) {
    return FxHistoryCompanion(
      currency: Value(currency),
      date: Value(date),
      cnyRate: Value(cnyRate),
      fetchedAt: Value(fetchedAt),
    );
  }

  factory FxHistoryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FxHistoryRow(
      currency: serializer.fromJson<String>(json['currency']),
      date: serializer.fromJson<String>(json['date']),
      cnyRate: serializer.fromJson<double>(json['cnyRate']),
      fetchedAt: serializer.fromJson<DateTime>(json['fetchedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'currency': serializer.toJson<String>(currency),
      'date': serializer.toJson<String>(date),
      'cnyRate': serializer.toJson<double>(cnyRate),
      'fetchedAt': serializer.toJson<DateTime>(fetchedAt),
    };
  }

  FxHistoryRow copyWith({
    String? currency,
    String? date,
    double? cnyRate,
    DateTime? fetchedAt,
  }) => FxHistoryRow(
    currency: currency ?? this.currency,
    date: date ?? this.date,
    cnyRate: cnyRate ?? this.cnyRate,
    fetchedAt: fetchedAt ?? this.fetchedAt,
  );
  FxHistoryRow copyWithCompanion(FxHistoryCompanion data) {
    return FxHistoryRow(
      currency: data.currency.present ? data.currency.value : this.currency,
      date: data.date.present ? data.date.value : this.date,
      cnyRate: data.cnyRate.present ? data.cnyRate.value : this.cnyRate,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FxHistoryRow(')
          ..write('currency: $currency, ')
          ..write('date: $date, ')
          ..write('cnyRate: $cnyRate, ')
          ..write('fetchedAt: $fetchedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(currency, date, cnyRate, fetchedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FxHistoryRow &&
          other.currency == this.currency &&
          other.date == this.date &&
          other.cnyRate == this.cnyRate &&
          other.fetchedAt == this.fetchedAt);
}

class FxHistoryCompanion extends UpdateCompanion<FxHistoryRow> {
  final Value<String> currency;
  final Value<String> date;
  final Value<double> cnyRate;
  final Value<DateTime> fetchedAt;
  final Value<int> rowid;
  const FxHistoryCompanion({
    this.currency = const Value.absent(),
    this.date = const Value.absent(),
    this.cnyRate = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  FxHistoryCompanion.insert({
    required String currency,
    required String date,
    required double cnyRate,
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : currency = Value(currency),
       date = Value(date),
       cnyRate = Value(cnyRate);
  static Insertable<FxHistoryRow> custom({
    Expression<String>? currency,
    Expression<String>? date,
    Expression<double>? cnyRate,
    Expression<DateTime>? fetchedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (currency != null) 'currency': currency,
      if (date != null) 'date': date,
      if (cnyRate != null) 'cny_rate': cnyRate,
      if (fetchedAt != null) 'fetched_at': fetchedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  FxHistoryCompanion copyWith({
    Value<String>? currency,
    Value<String>? date,
    Value<double>? cnyRate,
    Value<DateTime>? fetchedAt,
    Value<int>? rowid,
  }) {
    return FxHistoryCompanion(
      currency: currency ?? this.currency,
      date: date ?? this.date,
      cnyRate: cnyRate ?? this.cnyRate,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (currency.present) {
      map['currency'] = Variable<String>(currency.value);
    }
    if (date.present) {
      map['date'] = Variable<String>(date.value);
    }
    if (cnyRate.present) {
      map['cny_rate'] = Variable<double>(cnyRate.value);
    }
    if (fetchedAt.present) {
      map['fetched_at'] = Variable<DateTime>(fetchedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FxHistoryCompanion(')
          ..write('currency: $currency, ')
          ..write('date: $date, ')
          ..write('cnyRate: $cnyRate, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SnapshotsTable extends Snapshots
    with TableInfo<$SnapshotsTable, SnapshotRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SnapshotsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _dateMeta = const VerificationMeta('date');
  @override
  late final GeneratedColumn<String> date = GeneratedColumn<String>(
    'date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _currencyMeta = const VerificationMeta(
    'currency',
  );
  @override
  late final GeneratedColumn<String> currency = GeneratedColumn<String>(
    'currency',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('CNY'),
  );
  static const VerificationMeta _totalValueMeta = const VerificationMeta(
    'totalValue',
  );
  @override
  late final GeneratedColumn<double> totalValue = GeneratedColumn<double>(
    'total_value',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _totalCostMeta = const VerificationMeta(
    'totalCost',
  );
  @override
  late final GeneratedColumn<double> totalCost = GeneratedColumn<double>(
    'total_cost',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _liabilitiesMeta = const VerificationMeta(
    'liabilities',
  );
  @override
  late final GeneratedColumn<double> liabilities = GeneratedColumn<double>(
    'liabilities',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _holdingValuesMeta = const VerificationMeta(
    'holdingValues',
  );
  @override
  late final GeneratedColumn<String> holdingValues = GeneratedColumn<String>(
    'holding_values',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _realizedProfitMeta = const VerificationMeta(
    'realizedProfit',
  );
  @override
  late final GeneratedColumn<double> realizedProfit = GeneratedColumn<double>(
    'realized_profit',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _profitAdjustmentMeta = const VerificationMeta(
    'profitAdjustment',
  );
  @override
  late final GeneratedColumn<double> profitAdjustment = GeneratedColumn<double>(
    'profit_adjustment',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    date,
    currency,
    totalValue,
    totalCost,
    liabilities,
    holdingValues,
    realizedProfit,
    profitAdjustment,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'snapshots';
  @override
  VerificationContext validateIntegrity(
    Insertable<SnapshotRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('date')) {
      context.handle(
        _dateMeta,
        date.isAcceptableOrUnknown(data['date']!, _dateMeta),
      );
    } else if (isInserting) {
      context.missing(_dateMeta);
    }
    if (data.containsKey('currency')) {
      context.handle(
        _currencyMeta,
        currency.isAcceptableOrUnknown(data['currency']!, _currencyMeta),
      );
    }
    if (data.containsKey('total_value')) {
      context.handle(
        _totalValueMeta,
        totalValue.isAcceptableOrUnknown(data['total_value']!, _totalValueMeta),
      );
    } else if (isInserting) {
      context.missing(_totalValueMeta);
    }
    if (data.containsKey('total_cost')) {
      context.handle(
        _totalCostMeta,
        totalCost.isAcceptableOrUnknown(data['total_cost']!, _totalCostMeta),
      );
    } else if (isInserting) {
      context.missing(_totalCostMeta);
    }
    if (data.containsKey('liabilities')) {
      context.handle(
        _liabilitiesMeta,
        liabilities.isAcceptableOrUnknown(
          data['liabilities']!,
          _liabilitiesMeta,
        ),
      );
    }
    if (data.containsKey('holding_values')) {
      context.handle(
        _holdingValuesMeta,
        holdingValues.isAcceptableOrUnknown(
          data['holding_values']!,
          _holdingValuesMeta,
        ),
      );
    }
    if (data.containsKey('realized_profit')) {
      context.handle(
        _realizedProfitMeta,
        realizedProfit.isAcceptableOrUnknown(
          data['realized_profit']!,
          _realizedProfitMeta,
        ),
      );
    }
    if (data.containsKey('profit_adjustment')) {
      context.handle(
        _profitAdjustmentMeta,
        profitAdjustment.isAcceptableOrUnknown(
          data['profit_adjustment']!,
          _profitAdjustmentMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {date, currency};
  @override
  SnapshotRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SnapshotRow(
      date: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}date'],
      )!,
      currency: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}currency'],
      )!,
      totalValue: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}total_value'],
      )!,
      totalCost: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}total_cost'],
      )!,
      liabilities: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}liabilities'],
      )!,
      holdingValues: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}holding_values'],
      ),
      realizedProfit: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}realized_profit'],
      ),
      profitAdjustment: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}profit_adjustment'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $SnapshotsTable createAlias(String alias) {
    return $SnapshotsTable(attachedDatabase, alias);
  }
}

class SnapshotRow extends DataClass implements Insertable<SnapshotRow> {
  final String date;
  final String currency;
  final double totalValue;
  final double totalCost;

  /// Outstanding liabilities on that day, so the earning view can exclude
  /// principal repayments/borrowing from the return (cash-flow, not gain).
  final double liabilities;

  /// CNY holding valuations captured in the same write as the aggregate.
  /// Null on older snapshots; never reconstruct those with today's quotes.
  final String? holdingValues;

  /// Cumulative gains realized by sales outside tracked accounts, in CNY.
  final double? realizedProfit;

  /// Cumulative cash-flow corrections in CNY: retain gains distributed by
  /// withdrawals and remove dividends counted both in cash and reduced cost.
  /// Null identifies snapshots written before these corrections were recorded.
  final double? profitAdjustment;

  /// Last time this day's value was (re)derived.
  ///
  /// Doubles as the cross-device last-write-wins version for snapshots
  /// (`SyncFormatter.snapshotToRow` maps it to `updatedAt`), so it must be
  /// written explicitly on every recompute: a snapshot is derived data and
  /// is rewritten whenever the underlying prices or holdings change, and
  /// that correction has to be able to win the merge. Leaving the column
  /// default in place froze the version at the day's first write.
  final DateTime createdAt;
  const SnapshotRow({
    required this.date,
    required this.currency,
    required this.totalValue,
    required this.totalCost,
    required this.liabilities,
    this.holdingValues,
    this.realizedProfit,
    this.profitAdjustment,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['date'] = Variable<String>(date);
    map['currency'] = Variable<String>(currency);
    map['total_value'] = Variable<double>(totalValue);
    map['total_cost'] = Variable<double>(totalCost);
    map['liabilities'] = Variable<double>(liabilities);
    if (!nullToAbsent || holdingValues != null) {
      map['holding_values'] = Variable<String>(holdingValues);
    }
    if (!nullToAbsent || realizedProfit != null) {
      map['realized_profit'] = Variable<double>(realizedProfit);
    }
    if (!nullToAbsent || profitAdjustment != null) {
      map['profit_adjustment'] = Variable<double>(profitAdjustment);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  SnapshotsCompanion toCompanion(bool nullToAbsent) {
    return SnapshotsCompanion(
      date: Value(date),
      currency: Value(currency),
      totalValue: Value(totalValue),
      totalCost: Value(totalCost),
      liabilities: Value(liabilities),
      holdingValues: holdingValues == null && nullToAbsent
          ? const Value.absent()
          : Value(holdingValues),
      realizedProfit: realizedProfit == null && nullToAbsent
          ? const Value.absent()
          : Value(realizedProfit),
      profitAdjustment: profitAdjustment == null && nullToAbsent
          ? const Value.absent()
          : Value(profitAdjustment),
      createdAt: Value(createdAt),
    );
  }

  factory SnapshotRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SnapshotRow(
      date: serializer.fromJson<String>(json['date']),
      currency: serializer.fromJson<String>(json['currency']),
      totalValue: serializer.fromJson<double>(json['totalValue']),
      totalCost: serializer.fromJson<double>(json['totalCost']),
      liabilities: serializer.fromJson<double>(json['liabilities']),
      holdingValues: serializer.fromJson<String?>(json['holdingValues']),
      realizedProfit: serializer.fromJson<double?>(json['realizedProfit']),
      profitAdjustment: serializer.fromJson<double?>(json['profitAdjustment']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'date': serializer.toJson<String>(date),
      'currency': serializer.toJson<String>(currency),
      'totalValue': serializer.toJson<double>(totalValue),
      'totalCost': serializer.toJson<double>(totalCost),
      'liabilities': serializer.toJson<double>(liabilities),
      'holdingValues': serializer.toJson<String?>(holdingValues),
      'realizedProfit': serializer.toJson<double?>(realizedProfit),
      'profitAdjustment': serializer.toJson<double?>(profitAdjustment),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  SnapshotRow copyWith({
    String? date,
    String? currency,
    double? totalValue,
    double? totalCost,
    double? liabilities,
    Value<String?> holdingValues = const Value.absent(),
    Value<double?> realizedProfit = const Value.absent(),
    Value<double?> profitAdjustment = const Value.absent(),
    DateTime? createdAt,
  }) => SnapshotRow(
    date: date ?? this.date,
    currency: currency ?? this.currency,
    totalValue: totalValue ?? this.totalValue,
    totalCost: totalCost ?? this.totalCost,
    liabilities: liabilities ?? this.liabilities,
    holdingValues: holdingValues.present
        ? holdingValues.value
        : this.holdingValues,
    realizedProfit: realizedProfit.present
        ? realizedProfit.value
        : this.realizedProfit,
    profitAdjustment: profitAdjustment.present
        ? profitAdjustment.value
        : this.profitAdjustment,
    createdAt: createdAt ?? this.createdAt,
  );
  SnapshotRow copyWithCompanion(SnapshotsCompanion data) {
    return SnapshotRow(
      date: data.date.present ? data.date.value : this.date,
      currency: data.currency.present ? data.currency.value : this.currency,
      totalValue: data.totalValue.present
          ? data.totalValue.value
          : this.totalValue,
      totalCost: data.totalCost.present ? data.totalCost.value : this.totalCost,
      liabilities: data.liabilities.present
          ? data.liabilities.value
          : this.liabilities,
      holdingValues: data.holdingValues.present
          ? data.holdingValues.value
          : this.holdingValues,
      realizedProfit: data.realizedProfit.present
          ? data.realizedProfit.value
          : this.realizedProfit,
      profitAdjustment: data.profitAdjustment.present
          ? data.profitAdjustment.value
          : this.profitAdjustment,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SnapshotRow(')
          ..write('date: $date, ')
          ..write('currency: $currency, ')
          ..write('totalValue: $totalValue, ')
          ..write('totalCost: $totalCost, ')
          ..write('liabilities: $liabilities, ')
          ..write('holdingValues: $holdingValues, ')
          ..write('realizedProfit: $realizedProfit, ')
          ..write('profitAdjustment: $profitAdjustment, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    date,
    currency,
    totalValue,
    totalCost,
    liabilities,
    holdingValues,
    realizedProfit,
    profitAdjustment,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SnapshotRow &&
          other.date == this.date &&
          other.currency == this.currency &&
          other.totalValue == this.totalValue &&
          other.totalCost == this.totalCost &&
          other.liabilities == this.liabilities &&
          other.holdingValues == this.holdingValues &&
          other.realizedProfit == this.realizedProfit &&
          other.profitAdjustment == this.profitAdjustment &&
          other.createdAt == this.createdAt);
}

class SnapshotsCompanion extends UpdateCompanion<SnapshotRow> {
  final Value<String> date;
  final Value<String> currency;
  final Value<double> totalValue;
  final Value<double> totalCost;
  final Value<double> liabilities;
  final Value<String?> holdingValues;
  final Value<double?> realizedProfit;
  final Value<double?> profitAdjustment;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const SnapshotsCompanion({
    this.date = const Value.absent(),
    this.currency = const Value.absent(),
    this.totalValue = const Value.absent(),
    this.totalCost = const Value.absent(),
    this.liabilities = const Value.absent(),
    this.holdingValues = const Value.absent(),
    this.realizedProfit = const Value.absent(),
    this.profitAdjustment = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SnapshotsCompanion.insert({
    required String date,
    this.currency = const Value.absent(),
    required double totalValue,
    required double totalCost,
    this.liabilities = const Value.absent(),
    this.holdingValues = const Value.absent(),
    this.realizedProfit = const Value.absent(),
    this.profitAdjustment = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : date = Value(date),
       totalValue = Value(totalValue),
       totalCost = Value(totalCost);
  static Insertable<SnapshotRow> custom({
    Expression<String>? date,
    Expression<String>? currency,
    Expression<double>? totalValue,
    Expression<double>? totalCost,
    Expression<double>? liabilities,
    Expression<String>? holdingValues,
    Expression<double>? realizedProfit,
    Expression<double>? profitAdjustment,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (date != null) 'date': date,
      if (currency != null) 'currency': currency,
      if (totalValue != null) 'total_value': totalValue,
      if (totalCost != null) 'total_cost': totalCost,
      if (liabilities != null) 'liabilities': liabilities,
      if (holdingValues != null) 'holding_values': holdingValues,
      if (realizedProfit != null) 'realized_profit': realizedProfit,
      if (profitAdjustment != null) 'profit_adjustment': profitAdjustment,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SnapshotsCompanion copyWith({
    Value<String>? date,
    Value<String>? currency,
    Value<double>? totalValue,
    Value<double>? totalCost,
    Value<double>? liabilities,
    Value<String?>? holdingValues,
    Value<double?>? realizedProfit,
    Value<double?>? profitAdjustment,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return SnapshotsCompanion(
      date: date ?? this.date,
      currency: currency ?? this.currency,
      totalValue: totalValue ?? this.totalValue,
      totalCost: totalCost ?? this.totalCost,
      liabilities: liabilities ?? this.liabilities,
      holdingValues: holdingValues ?? this.holdingValues,
      realizedProfit: realizedProfit ?? this.realizedProfit,
      profitAdjustment: profitAdjustment ?? this.profitAdjustment,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (date.present) {
      map['date'] = Variable<String>(date.value);
    }
    if (currency.present) {
      map['currency'] = Variable<String>(currency.value);
    }
    if (totalValue.present) {
      map['total_value'] = Variable<double>(totalValue.value);
    }
    if (totalCost.present) {
      map['total_cost'] = Variable<double>(totalCost.value);
    }
    if (liabilities.present) {
      map['liabilities'] = Variable<double>(liabilities.value);
    }
    if (holdingValues.present) {
      map['holding_values'] = Variable<String>(holdingValues.value);
    }
    if (realizedProfit.present) {
      map['realized_profit'] = Variable<double>(realizedProfit.value);
    }
    if (profitAdjustment.present) {
      map['profit_adjustment'] = Variable<double>(profitAdjustment.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SnapshotsCompanion(')
          ..write('date: $date, ')
          ..write('currency: $currency, ')
          ..write('totalValue: $totalValue, ')
          ..write('totalCost: $totalCost, ')
          ..write('liabilities: $liabilities, ')
          ..write('holdingValues: $holdingValues, ')
          ..write('realizedProfit: $realizedProfit, ')
          ..write('profitAdjustment: $profitAdjustment, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AlertRulesTable extends AlertRules
    with TableInfo<$AlertRulesTable, AlertRuleRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AlertRulesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _uuidMeta = const VerificationMeta('uuid');
  @override
  late final GeneratedColumn<String> uuid = GeneratedColumn<String>(
    'uuid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _paramsMeta = const VerificationMeta('params');
  @override
  late final GeneratedColumn<String> params = GeneratedColumn<String>(
    'params',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _enabledMeta = const VerificationMeta(
    'enabled',
  );
  @override
  late final GeneratedColumn<bool> enabled = GeneratedColumn<bool>(
    'enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("enabled" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    uuid,
    type,
    name,
    params,
    enabled,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'alert_rules';
  @override
  VerificationContext validateIntegrity(
    Insertable<AlertRuleRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('uuid')) {
      context.handle(
        _uuidMeta,
        uuid.isAcceptableOrUnknown(data['uuid']!, _uuidMeta),
      );
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('params')) {
      context.handle(
        _paramsMeta,
        params.isAcceptableOrUnknown(data['params']!, _paramsMeta),
      );
    }
    if (data.containsKey('enabled')) {
      context.handle(
        _enabledMeta,
        enabled.isAcceptableOrUnknown(data['enabled']!, _enabledMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AlertRuleRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AlertRuleRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      uuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uuid'],
      ),
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      params: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}params'],
      )!,
      enabled: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}enabled'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $AlertRulesTable createAlias(String alias) {
    return $AlertRulesTable(attachedDatabase, alias);
  }
}

class AlertRuleRow extends DataClass implements Insertable<AlertRuleRow> {
  final int id;
  final String? uuid;
  final String type;
  final String name;
  final String params;
  final bool enabled;
  final DateTime createdAt;
  final DateTime updatedAt;
  const AlertRuleRow({
    required this.id,
    this.uuid,
    required this.type,
    required this.name,
    required this.params,
    required this.enabled,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    if (!nullToAbsent || uuid != null) {
      map['uuid'] = Variable<String>(uuid);
    }
    map['type'] = Variable<String>(type);
    map['name'] = Variable<String>(name);
    map['params'] = Variable<String>(params);
    map['enabled'] = Variable<bool>(enabled);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  AlertRulesCompanion toCompanion(bool nullToAbsent) {
    return AlertRulesCompanion(
      id: Value(id),
      uuid: uuid == null && nullToAbsent ? const Value.absent() : Value(uuid),
      type: Value(type),
      name: Value(name),
      params: Value(params),
      enabled: Value(enabled),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory AlertRuleRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AlertRuleRow(
      id: serializer.fromJson<int>(json['id']),
      uuid: serializer.fromJson<String?>(json['uuid']),
      type: serializer.fromJson<String>(json['type']),
      name: serializer.fromJson<String>(json['name']),
      params: serializer.fromJson<String>(json['params']),
      enabled: serializer.fromJson<bool>(json['enabled']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'uuid': serializer.toJson<String?>(uuid),
      'type': serializer.toJson<String>(type),
      'name': serializer.toJson<String>(name),
      'params': serializer.toJson<String>(params),
      'enabled': serializer.toJson<bool>(enabled),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  AlertRuleRow copyWith({
    int? id,
    Value<String?> uuid = const Value.absent(),
    String? type,
    String? name,
    String? params,
    bool? enabled,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => AlertRuleRow(
    id: id ?? this.id,
    uuid: uuid.present ? uuid.value : this.uuid,
    type: type ?? this.type,
    name: name ?? this.name,
    params: params ?? this.params,
    enabled: enabled ?? this.enabled,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  AlertRuleRow copyWithCompanion(AlertRulesCompanion data) {
    return AlertRuleRow(
      id: data.id.present ? data.id.value : this.id,
      uuid: data.uuid.present ? data.uuid.value : this.uuid,
      type: data.type.present ? data.type.value : this.type,
      name: data.name.present ? data.name.value : this.name,
      params: data.params.present ? data.params.value : this.params,
      enabled: data.enabled.present ? data.enabled.value : this.enabled,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AlertRuleRow(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('type: $type, ')
          ..write('name: $name, ')
          ..write('params: $params, ')
          ..write('enabled: $enabled, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, uuid, type, name, params, enabled, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AlertRuleRow &&
          other.id == this.id &&
          other.uuid == this.uuid &&
          other.type == this.type &&
          other.name == this.name &&
          other.params == this.params &&
          other.enabled == this.enabled &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class AlertRulesCompanion extends UpdateCompanion<AlertRuleRow> {
  final Value<int> id;
  final Value<String?> uuid;
  final Value<String> type;
  final Value<String> name;
  final Value<String> params;
  final Value<bool> enabled;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  const AlertRulesCompanion({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    this.type = const Value.absent(),
    this.name = const Value.absent(),
    this.params = const Value.absent(),
    this.enabled = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
  });
  AlertRulesCompanion.insert({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    required String type,
    required String name,
    this.params = const Value.absent(),
    this.enabled = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
  }) : type = Value(type),
       name = Value(name);
  static Insertable<AlertRuleRow> custom({
    Expression<int>? id,
    Expression<String>? uuid,
    Expression<String>? type,
    Expression<String>? name,
    Expression<String>? params,
    Expression<bool>? enabled,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (uuid != null) 'uuid': uuid,
      if (type != null) 'type': type,
      if (name != null) 'name': name,
      if (params != null) 'params': params,
      if (enabled != null) 'enabled': enabled,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
    });
  }

  AlertRulesCompanion copyWith({
    Value<int>? id,
    Value<String?>? uuid,
    Value<String>? type,
    Value<String>? name,
    Value<String>? params,
    Value<bool>? enabled,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
  }) {
    return AlertRulesCompanion(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      type: type ?? this.type,
      name: name ?? this.name,
      params: params ?? this.params,
      enabled: enabled ?? this.enabled,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (uuid.present) {
      map['uuid'] = Variable<String>(uuid.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (params.present) {
      map['params'] = Variable<String>(params.value);
    }
    if (enabled.present) {
      map['enabled'] = Variable<bool>(enabled.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AlertRulesCompanion(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('type: $type, ')
          ..write('name: $name, ')
          ..write('params: $params, ')
          ..write('enabled: $enabled, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }
}

class $AlertEventsTable extends AlertEvents
    with TableInfo<$AlertEventsTable, AlertEventRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AlertEventsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _ruleIdMeta = const VerificationMeta('ruleId');
  @override
  late final GeneratedColumn<int> ruleId = GeneratedColumn<int>(
    'rule_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES alert_rules (id)',
    ),
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _messageMeta = const VerificationMeta(
    'message',
  );
  @override
  late final GeneratedColumn<String> message = GeneratedColumn<String>(
    'message',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _triggeredAtMeta = const VerificationMeta(
    'triggeredAt',
  );
  @override
  late final GeneratedColumn<DateTime> triggeredAt = GeneratedColumn<DateTime>(
    'triggered_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    ruleId,
    title,
    message,
    triggeredAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'alert_events';
  @override
  VerificationContext validateIntegrity(
    Insertable<AlertEventRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('rule_id')) {
      context.handle(
        _ruleIdMeta,
        ruleId.isAcceptableOrUnknown(data['rule_id']!, _ruleIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ruleIdMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('message')) {
      context.handle(
        _messageMeta,
        message.isAcceptableOrUnknown(data['message']!, _messageMeta),
      );
    } else if (isInserting) {
      context.missing(_messageMeta);
    }
    if (data.containsKey('triggered_at')) {
      context.handle(
        _triggeredAtMeta,
        triggeredAt.isAcceptableOrUnknown(
          data['triggered_at']!,
          _triggeredAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AlertEventRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AlertEventRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      ruleId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}rule_id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      message: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}message'],
      )!,
      triggeredAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}triggered_at'],
      )!,
    );
  }

  @override
  $AlertEventsTable createAlias(String alias) {
    return $AlertEventsTable(attachedDatabase, alias);
  }
}

class AlertEventRow extends DataClass implements Insertable<AlertEventRow> {
  final int id;
  final int ruleId;
  final String title;
  final String message;
  final DateTime triggeredAt;
  const AlertEventRow({
    required this.id,
    required this.ruleId,
    required this.title,
    required this.message,
    required this.triggeredAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['rule_id'] = Variable<int>(ruleId);
    map['title'] = Variable<String>(title);
    map['message'] = Variable<String>(message);
    map['triggered_at'] = Variable<DateTime>(triggeredAt);
    return map;
  }

  AlertEventsCompanion toCompanion(bool nullToAbsent) {
    return AlertEventsCompanion(
      id: Value(id),
      ruleId: Value(ruleId),
      title: Value(title),
      message: Value(message),
      triggeredAt: Value(triggeredAt),
    );
  }

  factory AlertEventRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AlertEventRow(
      id: serializer.fromJson<int>(json['id']),
      ruleId: serializer.fromJson<int>(json['ruleId']),
      title: serializer.fromJson<String>(json['title']),
      message: serializer.fromJson<String>(json['message']),
      triggeredAt: serializer.fromJson<DateTime>(json['triggeredAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'ruleId': serializer.toJson<int>(ruleId),
      'title': serializer.toJson<String>(title),
      'message': serializer.toJson<String>(message),
      'triggeredAt': serializer.toJson<DateTime>(triggeredAt),
    };
  }

  AlertEventRow copyWith({
    int? id,
    int? ruleId,
    String? title,
    String? message,
    DateTime? triggeredAt,
  }) => AlertEventRow(
    id: id ?? this.id,
    ruleId: ruleId ?? this.ruleId,
    title: title ?? this.title,
    message: message ?? this.message,
    triggeredAt: triggeredAt ?? this.triggeredAt,
  );
  AlertEventRow copyWithCompanion(AlertEventsCompanion data) {
    return AlertEventRow(
      id: data.id.present ? data.id.value : this.id,
      ruleId: data.ruleId.present ? data.ruleId.value : this.ruleId,
      title: data.title.present ? data.title.value : this.title,
      message: data.message.present ? data.message.value : this.message,
      triggeredAt: data.triggeredAt.present
          ? data.triggeredAt.value
          : this.triggeredAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AlertEventRow(')
          ..write('id: $id, ')
          ..write('ruleId: $ruleId, ')
          ..write('title: $title, ')
          ..write('message: $message, ')
          ..write('triggeredAt: $triggeredAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, ruleId, title, message, triggeredAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AlertEventRow &&
          other.id == this.id &&
          other.ruleId == this.ruleId &&
          other.title == this.title &&
          other.message == this.message &&
          other.triggeredAt == this.triggeredAt);
}

class AlertEventsCompanion extends UpdateCompanion<AlertEventRow> {
  final Value<int> id;
  final Value<int> ruleId;
  final Value<String> title;
  final Value<String> message;
  final Value<DateTime> triggeredAt;
  const AlertEventsCompanion({
    this.id = const Value.absent(),
    this.ruleId = const Value.absent(),
    this.title = const Value.absent(),
    this.message = const Value.absent(),
    this.triggeredAt = const Value.absent(),
  });
  AlertEventsCompanion.insert({
    this.id = const Value.absent(),
    required int ruleId,
    required String title,
    required String message,
    this.triggeredAt = const Value.absent(),
  }) : ruleId = Value(ruleId),
       title = Value(title),
       message = Value(message);
  static Insertable<AlertEventRow> custom({
    Expression<int>? id,
    Expression<int>? ruleId,
    Expression<String>? title,
    Expression<String>? message,
    Expression<DateTime>? triggeredAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (ruleId != null) 'rule_id': ruleId,
      if (title != null) 'title': title,
      if (message != null) 'message': message,
      if (triggeredAt != null) 'triggered_at': triggeredAt,
    });
  }

  AlertEventsCompanion copyWith({
    Value<int>? id,
    Value<int>? ruleId,
    Value<String>? title,
    Value<String>? message,
    Value<DateTime>? triggeredAt,
  }) {
    return AlertEventsCompanion(
      id: id ?? this.id,
      ruleId: ruleId ?? this.ruleId,
      title: title ?? this.title,
      message: message ?? this.message,
      triggeredAt: triggeredAt ?? this.triggeredAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (ruleId.present) {
      map['rule_id'] = Variable<int>(ruleId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (message.present) {
      map['message'] = Variable<String>(message.value);
    }
    if (triggeredAt.present) {
      map['triggered_at'] = Variable<DateTime>(triggeredAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AlertEventsCompanion(')
          ..write('id: $id, ')
          ..write('ruleId: $ruleId, ')
          ..write('title: $title, ')
          ..write('message: $message, ')
          ..write('triggeredAt: $triggeredAt')
          ..write(')'))
        .toString();
  }
}

class $SettingsTable extends Settings
    with TableInfo<$SettingsTable, SettingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<SettingRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  SettingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SettingRow(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $SettingsTable createAlias(String alias) {
    return $SettingsTable(attachedDatabase, alias);
  }
}

class SettingRow extends DataClass implements Insertable<SettingRow> {
  final String key;
  final String value;
  const SettingRow({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  SettingsCompanion toCompanion(bool nullToAbsent) {
    return SettingsCompanion(key: Value(key), value: Value(value));
  }

  factory SettingRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SettingRow(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  SettingRow copyWith({String? key, String? value}) =>
      SettingRow(key: key ?? this.key, value: value ?? this.value);
  SettingRow copyWithCompanion(SettingsCompanion data) {
    return SettingRow(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SettingRow(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SettingRow &&
          other.key == this.key &&
          other.value == this.value);
}

class SettingsCompanion extends UpdateCompanion<SettingRow> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const SettingsCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SettingsCompanion.insert({
    required String key,
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : key = Value(key);
  static Insertable<SettingRow> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SettingsCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return SettingsCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SettingsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncTombstonesTable extends SyncTombstones
    with TableInfo<$SyncTombstonesTable, SyncTombstoneRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncTombstonesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tableMeta = const VerificationMeta('table');
  @override
  late final GeneratedColumn<String> table = GeneratedColumn<String>(
    'table',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rowKeyMeta = const VerificationMeta('rowKey');
  @override
  late final GeneratedColumn<String> rowKey = GeneratedColumn<String>(
    'row_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deletedAtMeta = const VerificationMeta(
    'deletedAt',
  );
  @override
  late final GeneratedColumn<DateTime> deletedAt = GeneratedColumn<DateTime>(
    'deleted_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [table, rowKey, deletedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_tombstones';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncTombstoneRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('table')) {
      context.handle(
        _tableMeta,
        table.isAcceptableOrUnknown(data['table']!, _tableMeta),
      );
    } else if (isInserting) {
      context.missing(_tableMeta);
    }
    if (data.containsKey('row_key')) {
      context.handle(
        _rowKeyMeta,
        rowKey.isAcceptableOrUnknown(data['row_key']!, _rowKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_rowKeyMeta);
    }
    if (data.containsKey('deleted_at')) {
      context.handle(
        _deletedAtMeta,
        deletedAt.isAcceptableOrUnknown(data['deleted_at']!, _deletedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {table, rowKey};
  @override
  SyncTombstoneRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncTombstoneRow(
      table: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}table'],
      )!,
      rowKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}row_key'],
      )!,
      deletedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}deleted_at'],
      )!,
    );
  }

  @override
  $SyncTombstonesTable createAlias(String alias) {
    return $SyncTombstonesTable(attachedDatabase, alias);
  }
}

class SyncTombstoneRow extends DataClass
    implements Insertable<SyncTombstoneRow> {
  /// Table name this tombstone belongs to (e.g. 'holdings').
  final String table;

  /// Row key as a string: the integer row id for id-keyed tables, or the
  /// composite key (e.g. 'date|currency') for keyed tables.
  final String rowKey;
  final DateTime deletedAt;
  const SyncTombstoneRow({
    required this.table,
    required this.rowKey,
    required this.deletedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['table'] = Variable<String>(table);
    map['row_key'] = Variable<String>(rowKey);
    map['deleted_at'] = Variable<DateTime>(deletedAt);
    return map;
  }

  SyncTombstonesCompanion toCompanion(bool nullToAbsent) {
    return SyncTombstonesCompanion(
      table: Value(table),
      rowKey: Value(rowKey),
      deletedAt: Value(deletedAt),
    );
  }

  factory SyncTombstoneRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncTombstoneRow(
      table: serializer.fromJson<String>(json['table']),
      rowKey: serializer.fromJson<String>(json['rowKey']),
      deletedAt: serializer.fromJson<DateTime>(json['deletedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'table': serializer.toJson<String>(table),
      'rowKey': serializer.toJson<String>(rowKey),
      'deletedAt': serializer.toJson<DateTime>(deletedAt),
    };
  }

  SyncTombstoneRow copyWith({
    String? table,
    String? rowKey,
    DateTime? deletedAt,
  }) => SyncTombstoneRow(
    table: table ?? this.table,
    rowKey: rowKey ?? this.rowKey,
    deletedAt: deletedAt ?? this.deletedAt,
  );
  SyncTombstoneRow copyWithCompanion(SyncTombstonesCompanion data) {
    return SyncTombstoneRow(
      table: data.table.present ? data.table.value : this.table,
      rowKey: data.rowKey.present ? data.rowKey.value : this.rowKey,
      deletedAt: data.deletedAt.present ? data.deletedAt.value : this.deletedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncTombstoneRow(')
          ..write('table: $table, ')
          ..write('rowKey: $rowKey, ')
          ..write('deletedAt: $deletedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(table, rowKey, deletedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncTombstoneRow &&
          other.table == this.table &&
          other.rowKey == this.rowKey &&
          other.deletedAt == this.deletedAt);
}

class SyncTombstonesCompanion extends UpdateCompanion<SyncTombstoneRow> {
  final Value<String> table;
  final Value<String> rowKey;
  final Value<DateTime> deletedAt;
  final Value<int> rowid;
  const SyncTombstonesCompanion({
    this.table = const Value.absent(),
    this.rowKey = const Value.absent(),
    this.deletedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncTombstonesCompanion.insert({
    required String table,
    required String rowKey,
    this.deletedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : table = Value(table),
       rowKey = Value(rowKey);
  static Insertable<SyncTombstoneRow> custom({
    Expression<String>? table,
    Expression<String>? rowKey,
    Expression<DateTime>? deletedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (table != null) 'table': table,
      if (rowKey != null) 'row_key': rowKey,
      if (deletedAt != null) 'deleted_at': deletedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncTombstonesCompanion copyWith({
    Value<String>? table,
    Value<String>? rowKey,
    Value<DateTime>? deletedAt,
    Value<int>? rowid,
  }) {
    return SyncTombstonesCompanion(
      table: table ?? this.table,
      rowKey: rowKey ?? this.rowKey,
      deletedAt: deletedAt ?? this.deletedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (table.present) {
      map['table'] = Variable<String>(table.value);
    }
    if (rowKey.present) {
      map['row_key'] = Variable<String>(rowKey.value);
    }
    if (deletedAt.present) {
      map['deleted_at'] = Variable<DateTime>(deletedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncTombstonesCompanion(')
          ..write('table: $table, ')
          ..write('rowKey: $rowKey, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LedgerEventsTable extends LedgerEvents
    with TableInfo<$LedgerEventsTable, LedgerEventRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LedgerEventsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _eventIdMeta = const VerificationMeta(
    'eventId',
  );
  @override
  late final GeneratedColumn<String> eventId = GeneratedColumn<String>(
    'event_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityTableMeta = const VerificationMeta(
    'entityTable',
  );
  @override
  late final GeneratedColumn<String> entityTable = GeneratedColumn<String>(
    'entity_table',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityUuidMeta = const VerificationMeta(
    'entityUuid',
  );
  @override
  late final GeneratedColumn<String> entityUuid = GeneratedColumn<String>(
    'entity_uuid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _opMeta = const VerificationMeta('op');
  @override
  late final GeneratedColumn<String> op = GeneratedColumn<String>(
    'op',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _hlcMeta = const VerificationMeta('hlc');
  @override
  late final GeneratedColumn<String> hlc = GeneratedColumn<String>(
    'hlc',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _syncedMeta = const VerificationMeta('synced');
  @override
  late final GeneratedColumn<bool> synced = GeneratedColumn<bool>(
    'synced',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("synced" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    eventId,
    entityTable,
    entityUuid,
    op,
    payload,
    hlc,
    deviceId,
    createdAt,
    synced,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'ledger_events';
  @override
  VerificationContext validateIntegrity(
    Insertable<LedgerEventRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('event_id')) {
      context.handle(
        _eventIdMeta,
        eventId.isAcceptableOrUnknown(data['event_id']!, _eventIdMeta),
      );
    } else if (isInserting) {
      context.missing(_eventIdMeta);
    }
    if (data.containsKey('entity_table')) {
      context.handle(
        _entityTableMeta,
        entityTable.isAcceptableOrUnknown(
          data['entity_table']!,
          _entityTableMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_entityTableMeta);
    }
    if (data.containsKey('entity_uuid')) {
      context.handle(
        _entityUuidMeta,
        entityUuid.isAcceptableOrUnknown(data['entity_uuid']!, _entityUuidMeta),
      );
    } else if (isInserting) {
      context.missing(_entityUuidMeta);
    }
    if (data.containsKey('op')) {
      context.handle(_opMeta, op.isAcceptableOrUnknown(data['op']!, _opMeta));
    } else if (isInserting) {
      context.missing(_opMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    }
    if (data.containsKey('hlc')) {
      context.handle(
        _hlcMeta,
        hlc.isAcceptableOrUnknown(data['hlc']!, _hlcMeta),
      );
    } else if (isInserting) {
      context.missing(_hlcMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('synced')) {
      context.handle(
        _syncedMeta,
        synced.isAcceptableOrUnknown(data['synced']!, _syncedMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {eventId};
  @override
  LedgerEventRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LedgerEventRow(
      eventId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}event_id'],
      )!,
      entityTable: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entity_table'],
      )!,
      entityUuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entity_uuid'],
      )!,
      op: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}op'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
      hlc: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}hlc'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      synced: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}synced'],
      )!,
    );
  }

  @override
  $LedgerEventsTable createAlias(String alias) {
    return $LedgerEventsTable(attachedDatabase, alias);
  }
}

class LedgerEventRow extends DataClass implements Insertable<LedgerEventRow> {
  final String eventId;
  final String entityTable;
  final String entityUuid;
  final String op;
  final String payload;
  final String hlc;
  final String deviceId;
  final DateTime createdAt;
  final bool synced;
  const LedgerEventRow({
    required this.eventId,
    required this.entityTable,
    required this.entityUuid,
    required this.op,
    required this.payload,
    required this.hlc,
    required this.deviceId,
    required this.createdAt,
    required this.synced,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['event_id'] = Variable<String>(eventId);
    map['entity_table'] = Variable<String>(entityTable);
    map['entity_uuid'] = Variable<String>(entityUuid);
    map['op'] = Variable<String>(op);
    map['payload'] = Variable<String>(payload);
    map['hlc'] = Variable<String>(hlc);
    map['device_id'] = Variable<String>(deviceId);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['synced'] = Variable<bool>(synced);
    return map;
  }

  LedgerEventsCompanion toCompanion(bool nullToAbsent) {
    return LedgerEventsCompanion(
      eventId: Value(eventId),
      entityTable: Value(entityTable),
      entityUuid: Value(entityUuid),
      op: Value(op),
      payload: Value(payload),
      hlc: Value(hlc),
      deviceId: Value(deviceId),
      createdAt: Value(createdAt),
      synced: Value(synced),
    );
  }

  factory LedgerEventRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LedgerEventRow(
      eventId: serializer.fromJson<String>(json['eventId']),
      entityTable: serializer.fromJson<String>(json['entityTable']),
      entityUuid: serializer.fromJson<String>(json['entityUuid']),
      op: serializer.fromJson<String>(json['op']),
      payload: serializer.fromJson<String>(json['payload']),
      hlc: serializer.fromJson<String>(json['hlc']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      synced: serializer.fromJson<bool>(json['synced']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'eventId': serializer.toJson<String>(eventId),
      'entityTable': serializer.toJson<String>(entityTable),
      'entityUuid': serializer.toJson<String>(entityUuid),
      'op': serializer.toJson<String>(op),
      'payload': serializer.toJson<String>(payload),
      'hlc': serializer.toJson<String>(hlc),
      'deviceId': serializer.toJson<String>(deviceId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'synced': serializer.toJson<bool>(synced),
    };
  }

  LedgerEventRow copyWith({
    String? eventId,
    String? entityTable,
    String? entityUuid,
    String? op,
    String? payload,
    String? hlc,
    String? deviceId,
    DateTime? createdAt,
    bool? synced,
  }) => LedgerEventRow(
    eventId: eventId ?? this.eventId,
    entityTable: entityTable ?? this.entityTable,
    entityUuid: entityUuid ?? this.entityUuid,
    op: op ?? this.op,
    payload: payload ?? this.payload,
    hlc: hlc ?? this.hlc,
    deviceId: deviceId ?? this.deviceId,
    createdAt: createdAt ?? this.createdAt,
    synced: synced ?? this.synced,
  );
  LedgerEventRow copyWithCompanion(LedgerEventsCompanion data) {
    return LedgerEventRow(
      eventId: data.eventId.present ? data.eventId.value : this.eventId,
      entityTable: data.entityTable.present
          ? data.entityTable.value
          : this.entityTable,
      entityUuid: data.entityUuid.present
          ? data.entityUuid.value
          : this.entityUuid,
      op: data.op.present ? data.op.value : this.op,
      payload: data.payload.present ? data.payload.value : this.payload,
      hlc: data.hlc.present ? data.hlc.value : this.hlc,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      synced: data.synced.present ? data.synced.value : this.synced,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LedgerEventRow(')
          ..write('eventId: $eventId, ')
          ..write('entityTable: $entityTable, ')
          ..write('entityUuid: $entityUuid, ')
          ..write('op: $op, ')
          ..write('payload: $payload, ')
          ..write('hlc: $hlc, ')
          ..write('deviceId: $deviceId, ')
          ..write('createdAt: $createdAt, ')
          ..write('synced: $synced')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    eventId,
    entityTable,
    entityUuid,
    op,
    payload,
    hlc,
    deviceId,
    createdAt,
    synced,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LedgerEventRow &&
          other.eventId == this.eventId &&
          other.entityTable == this.entityTable &&
          other.entityUuid == this.entityUuid &&
          other.op == this.op &&
          other.payload == this.payload &&
          other.hlc == this.hlc &&
          other.deviceId == this.deviceId &&
          other.createdAt == this.createdAt &&
          other.synced == this.synced);
}

class LedgerEventsCompanion extends UpdateCompanion<LedgerEventRow> {
  final Value<String> eventId;
  final Value<String> entityTable;
  final Value<String> entityUuid;
  final Value<String> op;
  final Value<String> payload;
  final Value<String> hlc;
  final Value<String> deviceId;
  final Value<DateTime> createdAt;
  final Value<bool> synced;
  final Value<int> rowid;
  const LedgerEventsCompanion({
    this.eventId = const Value.absent(),
    this.entityTable = const Value.absent(),
    this.entityUuid = const Value.absent(),
    this.op = const Value.absent(),
    this.payload = const Value.absent(),
    this.hlc = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.synced = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LedgerEventsCompanion.insert({
    required String eventId,
    required String entityTable,
    required String entityUuid,
    required String op,
    this.payload = const Value.absent(),
    required String hlc,
    required String deviceId,
    this.createdAt = const Value.absent(),
    this.synced = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : eventId = Value(eventId),
       entityTable = Value(entityTable),
       entityUuid = Value(entityUuid),
       op = Value(op),
       hlc = Value(hlc),
       deviceId = Value(deviceId);
  static Insertable<LedgerEventRow> custom({
    Expression<String>? eventId,
    Expression<String>? entityTable,
    Expression<String>? entityUuid,
    Expression<String>? op,
    Expression<String>? payload,
    Expression<String>? hlc,
    Expression<String>? deviceId,
    Expression<DateTime>? createdAt,
    Expression<bool>? synced,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (eventId != null) 'event_id': eventId,
      if (entityTable != null) 'entity_table': entityTable,
      if (entityUuid != null) 'entity_uuid': entityUuid,
      if (op != null) 'op': op,
      if (payload != null) 'payload': payload,
      if (hlc != null) 'hlc': hlc,
      if (deviceId != null) 'device_id': deviceId,
      if (createdAt != null) 'created_at': createdAt,
      if (synced != null) 'synced': synced,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LedgerEventsCompanion copyWith({
    Value<String>? eventId,
    Value<String>? entityTable,
    Value<String>? entityUuid,
    Value<String>? op,
    Value<String>? payload,
    Value<String>? hlc,
    Value<String>? deviceId,
    Value<DateTime>? createdAt,
    Value<bool>? synced,
    Value<int>? rowid,
  }) {
    return LedgerEventsCompanion(
      eventId: eventId ?? this.eventId,
      entityTable: entityTable ?? this.entityTable,
      entityUuid: entityUuid ?? this.entityUuid,
      op: op ?? this.op,
      payload: payload ?? this.payload,
      hlc: hlc ?? this.hlc,
      deviceId: deviceId ?? this.deviceId,
      createdAt: createdAt ?? this.createdAt,
      synced: synced ?? this.synced,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (eventId.present) {
      map['event_id'] = Variable<String>(eventId.value);
    }
    if (entityTable.present) {
      map['entity_table'] = Variable<String>(entityTable.value);
    }
    if (entityUuid.present) {
      map['entity_uuid'] = Variable<String>(entityUuid.value);
    }
    if (op.present) {
      map['op'] = Variable<String>(op.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (hlc.present) {
      map['hlc'] = Variable<String>(hlc.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (synced.present) {
      map['synced'] = Variable<bool>(synced.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LedgerEventsCompanion(')
          ..write('eventId: $eventId, ')
          ..write('entityTable: $entityTable, ')
          ..write('entityUuid: $entityUuid, ')
          ..write('op: $op, ')
          ..write('payload: $payload, ')
          ..write('hlc: $hlc, ')
          ..write('deviceId: $deviceId, ')
          ..write('createdAt: $createdAt, ')
          ..write('synced: $synced, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $AccountsTable accounts = $AccountsTable(this);
  late final $InstrumentsTable instruments = $InstrumentsTable(this);
  late final $HoldingsTable holdings = $HoldingsTable(this);
  late final $TransactionsTable transactions = $TransactionsTable(this);
  late final $PriceCacheTable priceCache = $PriceCacheTable(this);
  late final $PriceHistoryTable priceHistory = $PriceHistoryTable(this);
  late final $FxHistoryTable fxHistory = $FxHistoryTable(this);
  late final $SnapshotsTable snapshots = $SnapshotsTable(this);
  late final $AlertRulesTable alertRules = $AlertRulesTable(this);
  late final $AlertEventsTable alertEvents = $AlertEventsTable(this);
  late final $SettingsTable settings = $SettingsTable(this);
  late final $SyncTombstonesTable syncTombstones = $SyncTombstonesTable(this);
  late final $LedgerEventsTable ledgerEvents = $LedgerEventsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    accounts,
    instruments,
    holdings,
    transactions,
    priceCache,
    priceHistory,
    fxHistory,
    snapshots,
    alertRules,
    alertEvents,
    settings,
    syncTombstones,
    ledgerEvents,
  ];
}

typedef $$AccountsTableCreateCompanionBuilder =
    AccountsCompanion Function({
      Value<int> id,
      Value<String?> uuid,
      required String name,
      required String type,
      Value<String> currency,
      Value<bool?> isOperating,
      Value<String?> note,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
    });
typedef $$AccountsTableUpdateCompanionBuilder =
    AccountsCompanion Function({
      Value<int> id,
      Value<String?> uuid,
      Value<String> name,
      Value<String> type,
      Value<String> currency,
      Value<bool?> isOperating,
      Value<String?> note,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
    });

final class $$AccountsTableReferences
    extends BaseReferences<_$AppDatabase, $AccountsTable, AccountRow> {
  $$AccountsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$HoldingsTable, List<HoldingRow>>
  _holdingsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.holdings,
    aliasName: 'accounts__id__holdings__account_id',
  );

  $$HoldingsTableProcessedTableManager get holdingsRefs {
    final manager = $$HoldingsTableTableManager(
      $_db,
      $_db.holdings,
    ).filter((f) => f.accountId.id.sqlEquals($_itemColumn<int>('id')!));

    final cache = $_typedResult.readTableOrNull(_holdingsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$TransactionsTable, List<TransactionRow>>
  _transactionsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.transactions,
    aliasName: 'accounts__id__transactions__account_id',
  );

  $$TransactionsTableProcessedTableManager get transactionsRefs {
    final manager = $$TransactionsTableTableManager(
      $_db,
      $_db.transactions,
    ).filter((f) => f.accountId.id.sqlEquals($_itemColumn<int>('id')!));

    final cache = $_typedResult.readTableOrNull(_transactionsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$AccountsTableFilterComposer
    extends Composer<_$AppDatabase, $AccountsTable> {
  $$AccountsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isOperating => $composableBuilder(
    column: $table.isOperating,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> holdingsRefs(
    Expression<bool> Function($$HoldingsTableFilterComposer f) f,
  ) {
    final $$HoldingsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.accountId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableFilterComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> transactionsRefs(
    Expression<bool> Function($$TransactionsTableFilterComposer f) f,
  ) {
    final $$TransactionsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.transactions,
      getReferencedColumn: (t) => t.accountId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TransactionsTableFilterComposer(
            $db: $db,
            $table: $db.transactions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AccountsTableOrderingComposer
    extends Composer<_$AppDatabase, $AccountsTable> {
  $$AccountsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isOperating => $composableBuilder(
    column: $table.isOperating,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AccountsTableAnnotationComposer
    extends Composer<_$AppDatabase, $AccountsTable> {
  $$AccountsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get uuid =>
      $composableBuilder(column: $table.uuid, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<String> get currency =>
      $composableBuilder(column: $table.currency, builder: (column) => column);

  GeneratedColumn<bool> get isOperating => $composableBuilder(
    column: $table.isOperating,
    builder: (column) => column,
  );

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  Expression<T> holdingsRefs<T extends Object>(
    Expression<T> Function($$HoldingsTableAnnotationComposer a) f,
  ) {
    final $$HoldingsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.accountId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableAnnotationComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> transactionsRefs<T extends Object>(
    Expression<T> Function($$TransactionsTableAnnotationComposer a) f,
  ) {
    final $$TransactionsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.transactions,
      getReferencedColumn: (t) => t.accountId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TransactionsTableAnnotationComposer(
            $db: $db,
            $table: $db.transactions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AccountsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AccountsTable,
          AccountRow,
          $$AccountsTableFilterComposer,
          $$AccountsTableOrderingComposer,
          $$AccountsTableAnnotationComposer,
          $$AccountsTableCreateCompanionBuilder,
          $$AccountsTableUpdateCompanionBuilder,
          (AccountRow, $$AccountsTableReferences),
          AccountRow,
          PrefetchHooks Function({bool holdingsRefs, bool transactionsRefs})
        > {
  $$AccountsTableTableManager(_$AppDatabase db, $AccountsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AccountsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AccountsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AccountsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> uuid = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<String> currency = const Value.absent(),
                Value<bool?> isOperating = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => AccountsCompanion(
                id: id,
                uuid: uuid,
                name: name,
                type: type,
                currency: currency,
                isOperating: isOperating,
                note: note,
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> uuid = const Value.absent(),
                required String name,
                required String type,
                Value<String> currency = const Value.absent(),
                Value<bool?> isOperating = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => AccountsCompanion.insert(
                id: id,
                uuid: uuid,
                name: name,
                type: type,
                currency: currency,
                isOperating: isOperating,
                note: note,
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$AccountsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({holdingsRefs = false, transactionsRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (holdingsRefs) db.holdings,
                    if (transactionsRefs) db.transactions,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (holdingsRefs)
                        await $_getPrefetchedData<
                          AccountRow,
                          $AccountsTable,
                          HoldingRow
                        >(
                          currentTable: table,
                          referencedTable: $$AccountsTableReferences
                              ._holdingsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$AccountsTableReferences(
                                db,
                                table,
                                p0,
                              ).holdingsRefs,
                          referencedItemsForCurrentItem:
                              (item, referencedItems) => referencedItems.where(
                                (e) => e.accountId == item.id,
                              ),
                          typedResults: items,
                        ),
                      if (transactionsRefs)
                        await $_getPrefetchedData<
                          AccountRow,
                          $AccountsTable,
                          TransactionRow
                        >(
                          currentTable: table,
                          referencedTable: $$AccountsTableReferences
                              ._transactionsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$AccountsTableReferences(
                                db,
                                table,
                                p0,
                              ).transactionsRefs,
                          referencedItemsForCurrentItem:
                              (item, referencedItems) => referencedItems.where(
                                (e) => e.accountId == item.id,
                              ),
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$AccountsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AccountsTable,
      AccountRow,
      $$AccountsTableFilterComposer,
      $$AccountsTableOrderingComposer,
      $$AccountsTableAnnotationComposer,
      $$AccountsTableCreateCompanionBuilder,
      $$AccountsTableUpdateCompanionBuilder,
      (AccountRow, $$AccountsTableReferences),
      AccountRow,
      PrefetchHooks Function({bool holdingsRefs, bool transactionsRefs})
    >;
typedef $$InstrumentsTableCreateCompanionBuilder =
    InstrumentsCompanion Function({
      required String uuid,
      required String canonicalKey,
      required String name,
      required String assetType,
      required String pricingMode,
      Value<String> marketSource,
      Value<String?> symbol,
      Value<String> currency,
      Value<String?> exposureCategory,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });
typedef $$InstrumentsTableUpdateCompanionBuilder =
    InstrumentsCompanion Function({
      Value<String> uuid,
      Value<String> canonicalKey,
      Value<String> name,
      Value<String> assetType,
      Value<String> pricingMode,
      Value<String> marketSource,
      Value<String?> symbol,
      Value<String> currency,
      Value<String?> exposureCategory,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$InstrumentsTableFilterComposer
    extends Composer<_$AppDatabase, $InstrumentsTable> {
  $$InstrumentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get canonicalKey => $composableBuilder(
    column: $table.canonicalKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get assetType => $composableBuilder(
    column: $table.assetType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pricingMode => $composableBuilder(
    column: $table.pricingMode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get marketSource => $composableBuilder(
    column: $table.marketSource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get symbol => $composableBuilder(
    column: $table.symbol,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get exposureCategory => $composableBuilder(
    column: $table.exposureCategory,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$InstrumentsTableOrderingComposer
    extends Composer<_$AppDatabase, $InstrumentsTable> {
  $$InstrumentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get canonicalKey => $composableBuilder(
    column: $table.canonicalKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get assetType => $composableBuilder(
    column: $table.assetType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pricingMode => $composableBuilder(
    column: $table.pricingMode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get marketSource => $composableBuilder(
    column: $table.marketSource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get symbol => $composableBuilder(
    column: $table.symbol,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get exposureCategory => $composableBuilder(
    column: $table.exposureCategory,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$InstrumentsTableAnnotationComposer
    extends Composer<_$AppDatabase, $InstrumentsTable> {
  $$InstrumentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get uuid =>
      $composableBuilder(column: $table.uuid, builder: (column) => column);

  GeneratedColumn<String> get canonicalKey => $composableBuilder(
    column: $table.canonicalKey,
    builder: (column) => column,
  );

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get assetType =>
      $composableBuilder(column: $table.assetType, builder: (column) => column);

  GeneratedColumn<String> get pricingMode => $composableBuilder(
    column: $table.pricingMode,
    builder: (column) => column,
  );

  GeneratedColumn<String> get marketSource => $composableBuilder(
    column: $table.marketSource,
    builder: (column) => column,
  );

  GeneratedColumn<String> get symbol =>
      $composableBuilder(column: $table.symbol, builder: (column) => column);

  GeneratedColumn<String> get currency =>
      $composableBuilder(column: $table.currency, builder: (column) => column);

  GeneratedColumn<String> get exposureCategory => $composableBuilder(
    column: $table.exposureCategory,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$InstrumentsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $InstrumentsTable,
          InstrumentRow,
          $$InstrumentsTableFilterComposer,
          $$InstrumentsTableOrderingComposer,
          $$InstrumentsTableAnnotationComposer,
          $$InstrumentsTableCreateCompanionBuilder,
          $$InstrumentsTableUpdateCompanionBuilder,
          (
            InstrumentRow,
            BaseReferences<_$AppDatabase, $InstrumentsTable, InstrumentRow>,
          ),
          InstrumentRow,
          PrefetchHooks Function()
        > {
  $$InstrumentsTableTableManager(_$AppDatabase db, $InstrumentsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$InstrumentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$InstrumentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$InstrumentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> uuid = const Value.absent(),
                Value<String> canonicalKey = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> assetType = const Value.absent(),
                Value<String> pricingMode = const Value.absent(),
                Value<String> marketSource = const Value.absent(),
                Value<String?> symbol = const Value.absent(),
                Value<String> currency = const Value.absent(),
                Value<String?> exposureCategory = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => InstrumentsCompanion(
                uuid: uuid,
                canonicalKey: canonicalKey,
                name: name,
                assetType: assetType,
                pricingMode: pricingMode,
                marketSource: marketSource,
                symbol: symbol,
                currency: currency,
                exposureCategory: exposureCategory,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String uuid,
                required String canonicalKey,
                required String name,
                required String assetType,
                required String pricingMode,
                Value<String> marketSource = const Value.absent(),
                Value<String?> symbol = const Value.absent(),
                Value<String> currency = const Value.absent(),
                Value<String?> exposureCategory = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => InstrumentsCompanion.insert(
                uuid: uuid,
                canonicalKey: canonicalKey,
                name: name,
                assetType: assetType,
                pricingMode: pricingMode,
                marketSource: marketSource,
                symbol: symbol,
                currency: currency,
                exposureCategory: exposureCategory,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$InstrumentsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $InstrumentsTable,
      InstrumentRow,
      $$InstrumentsTableFilterComposer,
      $$InstrumentsTableOrderingComposer,
      $$InstrumentsTableAnnotationComposer,
      $$InstrumentsTableCreateCompanionBuilder,
      $$InstrumentsTableUpdateCompanionBuilder,
      (
        InstrumentRow,
        BaseReferences<_$AppDatabase, $InstrumentsTable, InstrumentRow>,
      ),
      InstrumentRow,
      PrefetchHooks Function()
    >;
typedef $$HoldingsTableCreateCompanionBuilder =
    HoldingsCompanion Function({
      Value<int> id,
      Value<String?> uuid,
      Value<String?> instrumentUuid,
      required int accountId,
      required String name,
      required String assetType,
      Value<String> marketSource,
      Value<String?> symbol,
      Value<double> quantity,
      Value<double> costPrice,
      Value<double> latestPrice,
      Value<String?> manualNavHistory,
      Value<String> currency,
      Value<double?> costFxRate,
      Value<DateTime?> purchaseDate,
      Value<String?> riskLevel,
      Value<String?> categoryOverride,
      Value<String?> note,
      Value<bool> archived,
      Value<bool> costRecorded,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
    });
typedef $$HoldingsTableUpdateCompanionBuilder =
    HoldingsCompanion Function({
      Value<int> id,
      Value<String?> uuid,
      Value<String?> instrumentUuid,
      Value<int> accountId,
      Value<String> name,
      Value<String> assetType,
      Value<String> marketSource,
      Value<String?> symbol,
      Value<double> quantity,
      Value<double> costPrice,
      Value<double> latestPrice,
      Value<String?> manualNavHistory,
      Value<String> currency,
      Value<double?> costFxRate,
      Value<DateTime?> purchaseDate,
      Value<String?> riskLevel,
      Value<String?> categoryOverride,
      Value<String?> note,
      Value<bool> archived,
      Value<bool> costRecorded,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
    });

final class $$HoldingsTableReferences
    extends BaseReferences<_$AppDatabase, $HoldingsTable, HoldingRow> {
  $$HoldingsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AccountsTable _accountIdTable(_$AppDatabase db) =>
      db.accounts.createAlias('holdings__account_id__accounts__id');

  $$AccountsTableProcessedTableManager get accountId {
    final $_column = $_itemColumn<int>('account_id')!;

    final manager = $$AccountsTableTableManager(
      $_db,
      $_db.accounts,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_accountIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$HoldingsTableFilterComposer
    extends Composer<_$AppDatabase, $HoldingsTable> {
  $$HoldingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get instrumentUuid => $composableBuilder(
    column: $table.instrumentUuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get assetType => $composableBuilder(
    column: $table.assetType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get marketSource => $composableBuilder(
    column: $table.marketSource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get symbol => $composableBuilder(
    column: $table.symbol,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get costPrice => $composableBuilder(
    column: $table.costPrice,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get latestPrice => $composableBuilder(
    column: $table.latestPrice,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get manualNavHistory => $composableBuilder(
    column: $table.manualNavHistory,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get costFxRate => $composableBuilder(
    column: $table.costFxRate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get purchaseDate => $composableBuilder(
    column: $table.purchaseDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get riskLevel => $composableBuilder(
    column: $table.riskLevel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get categoryOverride => $composableBuilder(
    column: $table.categoryOverride,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get costRecorded => $composableBuilder(
    column: $table.costRecorded,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  $$AccountsTableFilterComposer get accountId {
    final $$AccountsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.accounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AccountsTableFilterComposer(
            $db: $db,
            $table: $db.accounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HoldingsTableOrderingComposer
    extends Composer<_$AppDatabase, $HoldingsTable> {
  $$HoldingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get instrumentUuid => $composableBuilder(
    column: $table.instrumentUuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get assetType => $composableBuilder(
    column: $table.assetType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get marketSource => $composableBuilder(
    column: $table.marketSource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get symbol => $composableBuilder(
    column: $table.symbol,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get costPrice => $composableBuilder(
    column: $table.costPrice,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get latestPrice => $composableBuilder(
    column: $table.latestPrice,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get manualNavHistory => $composableBuilder(
    column: $table.manualNavHistory,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get costFxRate => $composableBuilder(
    column: $table.costFxRate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get purchaseDate => $composableBuilder(
    column: $table.purchaseDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get riskLevel => $composableBuilder(
    column: $table.riskLevel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get categoryOverride => $composableBuilder(
    column: $table.categoryOverride,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get costRecorded => $composableBuilder(
    column: $table.costRecorded,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$AccountsTableOrderingComposer get accountId {
    final $$AccountsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.accounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AccountsTableOrderingComposer(
            $db: $db,
            $table: $db.accounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HoldingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $HoldingsTable> {
  $$HoldingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get uuid =>
      $composableBuilder(column: $table.uuid, builder: (column) => column);

  GeneratedColumn<String> get instrumentUuid => $composableBuilder(
    column: $table.instrumentUuid,
    builder: (column) => column,
  );

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get assetType =>
      $composableBuilder(column: $table.assetType, builder: (column) => column);

  GeneratedColumn<String> get marketSource => $composableBuilder(
    column: $table.marketSource,
    builder: (column) => column,
  );

  GeneratedColumn<String> get symbol =>
      $composableBuilder(column: $table.symbol, builder: (column) => column);

  GeneratedColumn<double> get quantity =>
      $composableBuilder(column: $table.quantity, builder: (column) => column);

  GeneratedColumn<double> get costPrice =>
      $composableBuilder(column: $table.costPrice, builder: (column) => column);

  GeneratedColumn<double> get latestPrice => $composableBuilder(
    column: $table.latestPrice,
    builder: (column) => column,
  );

  GeneratedColumn<String> get manualNavHistory => $composableBuilder(
    column: $table.manualNavHistory,
    builder: (column) => column,
  );

  GeneratedColumn<String> get currency =>
      $composableBuilder(column: $table.currency, builder: (column) => column);

  GeneratedColumn<double> get costFxRate => $composableBuilder(
    column: $table.costFxRate,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get purchaseDate => $composableBuilder(
    column: $table.purchaseDate,
    builder: (column) => column,
  );

  GeneratedColumn<String> get riskLevel =>
      $composableBuilder(column: $table.riskLevel, builder: (column) => column);

  GeneratedColumn<String> get categoryOverride => $composableBuilder(
    column: $table.categoryOverride,
    builder: (column) => column,
  );

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<bool> get archived =>
      $composableBuilder(column: $table.archived, builder: (column) => column);

  GeneratedColumn<bool> get costRecorded => $composableBuilder(
    column: $table.costRecorded,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$AccountsTableAnnotationComposer get accountId {
    final $$AccountsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.accounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AccountsTableAnnotationComposer(
            $db: $db,
            $table: $db.accounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$HoldingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $HoldingsTable,
          HoldingRow,
          $$HoldingsTableFilterComposer,
          $$HoldingsTableOrderingComposer,
          $$HoldingsTableAnnotationComposer,
          $$HoldingsTableCreateCompanionBuilder,
          $$HoldingsTableUpdateCompanionBuilder,
          (HoldingRow, $$HoldingsTableReferences),
          HoldingRow,
          PrefetchHooks Function({bool accountId})
        > {
  $$HoldingsTableTableManager(_$AppDatabase db, $HoldingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HoldingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HoldingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HoldingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> uuid = const Value.absent(),
                Value<String?> instrumentUuid = const Value.absent(),
                Value<int> accountId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> assetType = const Value.absent(),
                Value<String> marketSource = const Value.absent(),
                Value<String?> symbol = const Value.absent(),
                Value<double> quantity = const Value.absent(),
                Value<double> costPrice = const Value.absent(),
                Value<double> latestPrice = const Value.absent(),
                Value<String?> manualNavHistory = const Value.absent(),
                Value<String> currency = const Value.absent(),
                Value<double?> costFxRate = const Value.absent(),
                Value<DateTime?> purchaseDate = const Value.absent(),
                Value<String?> riskLevel = const Value.absent(),
                Value<String?> categoryOverride = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<bool> archived = const Value.absent(),
                Value<bool> costRecorded = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => HoldingsCompanion(
                id: id,
                uuid: uuid,
                instrumentUuid: instrumentUuid,
                accountId: accountId,
                name: name,
                assetType: assetType,
                marketSource: marketSource,
                symbol: symbol,
                quantity: quantity,
                costPrice: costPrice,
                latestPrice: latestPrice,
                manualNavHistory: manualNavHistory,
                currency: currency,
                costFxRate: costFxRate,
                purchaseDate: purchaseDate,
                riskLevel: riskLevel,
                categoryOverride: categoryOverride,
                note: note,
                archived: archived,
                costRecorded: costRecorded,
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> uuid = const Value.absent(),
                Value<String?> instrumentUuid = const Value.absent(),
                required int accountId,
                required String name,
                required String assetType,
                Value<String> marketSource = const Value.absent(),
                Value<String?> symbol = const Value.absent(),
                Value<double> quantity = const Value.absent(),
                Value<double> costPrice = const Value.absent(),
                Value<double> latestPrice = const Value.absent(),
                Value<String?> manualNavHistory = const Value.absent(),
                Value<String> currency = const Value.absent(),
                Value<double?> costFxRate = const Value.absent(),
                Value<DateTime?> purchaseDate = const Value.absent(),
                Value<String?> riskLevel = const Value.absent(),
                Value<String?> categoryOverride = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<bool> archived = const Value.absent(),
                Value<bool> costRecorded = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => HoldingsCompanion.insert(
                id: id,
                uuid: uuid,
                instrumentUuid: instrumentUuid,
                accountId: accountId,
                name: name,
                assetType: assetType,
                marketSource: marketSource,
                symbol: symbol,
                quantity: quantity,
                costPrice: costPrice,
                latestPrice: latestPrice,
                manualNavHistory: manualNavHistory,
                currency: currency,
                costFxRate: costFxRate,
                purchaseDate: purchaseDate,
                riskLevel: riskLevel,
                categoryOverride: categoryOverride,
                note: note,
                archived: archived,
                costRecorded: costRecorded,
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$HoldingsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({accountId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (accountId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.accountId,
                                referencedTable: $$HoldingsTableReferences
                                    ._accountIdTable(db),
                                referencedColumn: $$HoldingsTableReferences
                                    ._accountIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$HoldingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $HoldingsTable,
      HoldingRow,
      $$HoldingsTableFilterComposer,
      $$HoldingsTableOrderingComposer,
      $$HoldingsTableAnnotationComposer,
      $$HoldingsTableCreateCompanionBuilder,
      $$HoldingsTableUpdateCompanionBuilder,
      (HoldingRow, $$HoldingsTableReferences),
      HoldingRow,
      PrefetchHooks Function({bool accountId})
    >;
typedef $$TransactionsTableCreateCompanionBuilder =
    TransactionsCompanion Function({
      Value<int> id,
      Value<String?> uuid,
      required int accountId,
      Value<int?> holdingId,
      Value<int?> cashSourceId,
      Value<int?> cashTargetId,
      required String type,
      Value<double?> quantity,
      Value<double?> price,
      required double amount,
      Value<String> currency,
      required DateTime occurredAt,
      Value<String?> note,
      Value<bool> costMoved,
      Value<double?> costMovedAmount,
      Value<double?> externalSellPrincipal,
      Value<bool> internalMove,
      Value<String?> redemptionGroup,
      Value<bool?> opensHolding,
      Value<int?> recordedAtMicros,
      Value<String?> legacySyncKey,
      Value<DateTime?> ledgerUpdatedAt,
      Value<DateTime> updatedAt,
    });
typedef $$TransactionsTableUpdateCompanionBuilder =
    TransactionsCompanion Function({
      Value<int> id,
      Value<String?> uuid,
      Value<int> accountId,
      Value<int?> holdingId,
      Value<int?> cashSourceId,
      Value<int?> cashTargetId,
      Value<String> type,
      Value<double?> quantity,
      Value<double?> price,
      Value<double> amount,
      Value<String> currency,
      Value<DateTime> occurredAt,
      Value<String?> note,
      Value<bool> costMoved,
      Value<double?> costMovedAmount,
      Value<double?> externalSellPrincipal,
      Value<bool> internalMove,
      Value<String?> redemptionGroup,
      Value<bool?> opensHolding,
      Value<int?> recordedAtMicros,
      Value<String?> legacySyncKey,
      Value<DateTime?> ledgerUpdatedAt,
      Value<DateTime> updatedAt,
    });

final class $$TransactionsTableReferences
    extends BaseReferences<_$AppDatabase, $TransactionsTable, TransactionRow> {
  $$TransactionsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AccountsTable _accountIdTable(_$AppDatabase db) =>
      db.accounts.createAlias('transactions__account_id__accounts__id');

  $$AccountsTableProcessedTableManager get accountId {
    final $_column = $_itemColumn<int>('account_id')!;

    final manager = $$AccountsTableTableManager(
      $_db,
      $_db.accounts,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_accountIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static $HoldingsTable _holdingIdTable(_$AppDatabase db) =>
      db.holdings.createAlias('transactions__holding_id__holdings__id');

  $$HoldingsTableProcessedTableManager? get holdingId {
    final $_column = $_itemColumn<int>('holding_id');
    if ($_column == null) return null;
    final manager = $$HoldingsTableTableManager(
      $_db,
      $_db.holdings,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_holdingIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static $HoldingsTable _cashSourceIdTable(_$AppDatabase db) =>
      db.holdings.createAlias('transactions__cash_source_id__holdings__id');

  $$HoldingsTableProcessedTableManager? get cashSourceId {
    final $_column = $_itemColumn<int>('cash_source_id');
    if ($_column == null) return null;
    final manager = $$HoldingsTableTableManager(
      $_db,
      $_db.holdings,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_cashSourceIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static $HoldingsTable _cashTargetIdTable(_$AppDatabase db) =>
      db.holdings.createAlias('transactions__cash_target_id__holdings__id');

  $$HoldingsTableProcessedTableManager? get cashTargetId {
    final $_column = $_itemColumn<int>('cash_target_id');
    if ($_column == null) return null;
    final manager = $$HoldingsTableTableManager(
      $_db,
      $_db.holdings,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_cashTargetIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$TransactionsTableFilterComposer
    extends Composer<_$AppDatabase, $TransactionsTable> {
  $$TransactionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get price => $composableBuilder(
    column: $table.price,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get amount => $composableBuilder(
    column: $table.amount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get occurredAt => $composableBuilder(
    column: $table.occurredAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get costMoved => $composableBuilder(
    column: $table.costMoved,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get costMovedAmount => $composableBuilder(
    column: $table.costMovedAmount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get externalSellPrincipal => $composableBuilder(
    column: $table.externalSellPrincipal,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get internalMove => $composableBuilder(
    column: $table.internalMove,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get redemptionGroup => $composableBuilder(
    column: $table.redemptionGroup,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get opensHolding => $composableBuilder(
    column: $table.opensHolding,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get recordedAtMicros => $composableBuilder(
    column: $table.recordedAtMicros,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get legacySyncKey => $composableBuilder(
    column: $table.legacySyncKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get ledgerUpdatedAt => $composableBuilder(
    column: $table.ledgerUpdatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  $$AccountsTableFilterComposer get accountId {
    final $$AccountsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.accounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AccountsTableFilterComposer(
            $db: $db,
            $table: $db.accounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableFilterComposer get holdingId {
    final $$HoldingsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.holdingId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableFilterComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableFilterComposer get cashSourceId {
    final $$HoldingsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.cashSourceId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableFilterComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableFilterComposer get cashTargetId {
    final $$HoldingsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.cashTargetId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableFilterComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TransactionsTableOrderingComposer
    extends Composer<_$AppDatabase, $TransactionsTable> {
  $$TransactionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get price => $composableBuilder(
    column: $table.price,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get amount => $composableBuilder(
    column: $table.amount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get occurredAt => $composableBuilder(
    column: $table.occurredAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get costMoved => $composableBuilder(
    column: $table.costMoved,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get costMovedAmount => $composableBuilder(
    column: $table.costMovedAmount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get externalSellPrincipal => $composableBuilder(
    column: $table.externalSellPrincipal,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get internalMove => $composableBuilder(
    column: $table.internalMove,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get redemptionGroup => $composableBuilder(
    column: $table.redemptionGroup,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get opensHolding => $composableBuilder(
    column: $table.opensHolding,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get recordedAtMicros => $composableBuilder(
    column: $table.recordedAtMicros,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get legacySyncKey => $composableBuilder(
    column: $table.legacySyncKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get ledgerUpdatedAt => $composableBuilder(
    column: $table.ledgerUpdatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$AccountsTableOrderingComposer get accountId {
    final $$AccountsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.accounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AccountsTableOrderingComposer(
            $db: $db,
            $table: $db.accounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableOrderingComposer get holdingId {
    final $$HoldingsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.holdingId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableOrderingComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableOrderingComposer get cashSourceId {
    final $$HoldingsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.cashSourceId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableOrderingComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableOrderingComposer get cashTargetId {
    final $$HoldingsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.cashTargetId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableOrderingComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TransactionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TransactionsTable> {
  $$TransactionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get uuid =>
      $composableBuilder(column: $table.uuid, builder: (column) => column);

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<double> get quantity =>
      $composableBuilder(column: $table.quantity, builder: (column) => column);

  GeneratedColumn<double> get price =>
      $composableBuilder(column: $table.price, builder: (column) => column);

  GeneratedColumn<double> get amount =>
      $composableBuilder(column: $table.amount, builder: (column) => column);

  GeneratedColumn<String> get currency =>
      $composableBuilder(column: $table.currency, builder: (column) => column);

  GeneratedColumn<DateTime> get occurredAt => $composableBuilder(
    column: $table.occurredAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<bool> get costMoved =>
      $composableBuilder(column: $table.costMoved, builder: (column) => column);

  GeneratedColumn<double> get costMovedAmount => $composableBuilder(
    column: $table.costMovedAmount,
    builder: (column) => column,
  );

  GeneratedColumn<double> get externalSellPrincipal => $composableBuilder(
    column: $table.externalSellPrincipal,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get internalMove => $composableBuilder(
    column: $table.internalMove,
    builder: (column) => column,
  );

  GeneratedColumn<String> get redemptionGroup => $composableBuilder(
    column: $table.redemptionGroup,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get opensHolding => $composableBuilder(
    column: $table.opensHolding,
    builder: (column) => column,
  );

  GeneratedColumn<int> get recordedAtMicros => $composableBuilder(
    column: $table.recordedAtMicros,
    builder: (column) => column,
  );

  GeneratedColumn<String> get legacySyncKey => $composableBuilder(
    column: $table.legacySyncKey,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get ledgerUpdatedAt => $composableBuilder(
    column: $table.ledgerUpdatedAt,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$AccountsTableAnnotationComposer get accountId {
    final $$AccountsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.accountId,
      referencedTable: $db.accounts,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AccountsTableAnnotationComposer(
            $db: $db,
            $table: $db.accounts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableAnnotationComposer get holdingId {
    final $$HoldingsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.holdingId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableAnnotationComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableAnnotationComposer get cashSourceId {
    final $$HoldingsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.cashSourceId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableAnnotationComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$HoldingsTableAnnotationComposer get cashTargetId {
    final $$HoldingsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.cashTargetId,
      referencedTable: $db.holdings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$HoldingsTableAnnotationComposer(
            $db: $db,
            $table: $db.holdings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TransactionsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TransactionsTable,
          TransactionRow,
          $$TransactionsTableFilterComposer,
          $$TransactionsTableOrderingComposer,
          $$TransactionsTableAnnotationComposer,
          $$TransactionsTableCreateCompanionBuilder,
          $$TransactionsTableUpdateCompanionBuilder,
          (TransactionRow, $$TransactionsTableReferences),
          TransactionRow,
          PrefetchHooks Function({
            bool accountId,
            bool holdingId,
            bool cashSourceId,
            bool cashTargetId,
          })
        > {
  $$TransactionsTableTableManager(_$AppDatabase db, $TransactionsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TransactionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TransactionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TransactionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> uuid = const Value.absent(),
                Value<int> accountId = const Value.absent(),
                Value<int?> holdingId = const Value.absent(),
                Value<int?> cashSourceId = const Value.absent(),
                Value<int?> cashTargetId = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<double?> quantity = const Value.absent(),
                Value<double?> price = const Value.absent(),
                Value<double> amount = const Value.absent(),
                Value<String> currency = const Value.absent(),
                Value<DateTime> occurredAt = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<bool> costMoved = const Value.absent(),
                Value<double?> costMovedAmount = const Value.absent(),
                Value<double?> externalSellPrincipal = const Value.absent(),
                Value<bool> internalMove = const Value.absent(),
                Value<String?> redemptionGroup = const Value.absent(),
                Value<bool?> opensHolding = const Value.absent(),
                Value<int?> recordedAtMicros = const Value.absent(),
                Value<String?> legacySyncKey = const Value.absent(),
                Value<DateTime?> ledgerUpdatedAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => TransactionsCompanion(
                id: id,
                uuid: uuid,
                accountId: accountId,
                holdingId: holdingId,
                cashSourceId: cashSourceId,
                cashTargetId: cashTargetId,
                type: type,
                quantity: quantity,
                price: price,
                amount: amount,
                currency: currency,
                occurredAt: occurredAt,
                note: note,
                costMoved: costMoved,
                costMovedAmount: costMovedAmount,
                externalSellPrincipal: externalSellPrincipal,
                internalMove: internalMove,
                redemptionGroup: redemptionGroup,
                opensHolding: opensHolding,
                recordedAtMicros: recordedAtMicros,
                legacySyncKey: legacySyncKey,
                ledgerUpdatedAt: ledgerUpdatedAt,
                updatedAt: updatedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> uuid = const Value.absent(),
                required int accountId,
                Value<int?> holdingId = const Value.absent(),
                Value<int?> cashSourceId = const Value.absent(),
                Value<int?> cashTargetId = const Value.absent(),
                required String type,
                Value<double?> quantity = const Value.absent(),
                Value<double?> price = const Value.absent(),
                required double amount,
                Value<String> currency = const Value.absent(),
                required DateTime occurredAt,
                Value<String?> note = const Value.absent(),
                Value<bool> costMoved = const Value.absent(),
                Value<double?> costMovedAmount = const Value.absent(),
                Value<double?> externalSellPrincipal = const Value.absent(),
                Value<bool> internalMove = const Value.absent(),
                Value<String?> redemptionGroup = const Value.absent(),
                Value<bool?> opensHolding = const Value.absent(),
                Value<int?> recordedAtMicros = const Value.absent(),
                Value<String?> legacySyncKey = const Value.absent(),
                Value<DateTime?> ledgerUpdatedAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => TransactionsCompanion.insert(
                id: id,
                uuid: uuid,
                accountId: accountId,
                holdingId: holdingId,
                cashSourceId: cashSourceId,
                cashTargetId: cashTargetId,
                type: type,
                quantity: quantity,
                price: price,
                amount: amount,
                currency: currency,
                occurredAt: occurredAt,
                note: note,
                costMoved: costMoved,
                costMovedAmount: costMovedAmount,
                externalSellPrincipal: externalSellPrincipal,
                internalMove: internalMove,
                redemptionGroup: redemptionGroup,
                opensHolding: opensHolding,
                recordedAtMicros: recordedAtMicros,
                legacySyncKey: legacySyncKey,
                ledgerUpdatedAt: ledgerUpdatedAt,
                updatedAt: updatedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$TransactionsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                accountId = false,
                holdingId = false,
                cashSourceId = false,
                cashTargetId = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (accountId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.accountId,
                                    referencedTable:
                                        $$TransactionsTableReferences
                                            ._accountIdTable(db),
                                    referencedColumn:
                                        $$TransactionsTableReferences
                                            ._accountIdTable(db)
                                            .id,
                                  )
                                  as T;
                        }
                        if (holdingId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.holdingId,
                                    referencedTable:
                                        $$TransactionsTableReferences
                                            ._holdingIdTable(db),
                                    referencedColumn:
                                        $$TransactionsTableReferences
                                            ._holdingIdTable(db)
                                            .id,
                                  )
                                  as T;
                        }
                        if (cashSourceId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.cashSourceId,
                                    referencedTable:
                                        $$TransactionsTableReferences
                                            ._cashSourceIdTable(db),
                                    referencedColumn:
                                        $$TransactionsTableReferences
                                            ._cashSourceIdTable(db)
                                            .id,
                                  )
                                  as T;
                        }
                        if (cashTargetId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.cashTargetId,
                                    referencedTable:
                                        $$TransactionsTableReferences
                                            ._cashTargetIdTable(db),
                                    referencedColumn:
                                        $$TransactionsTableReferences
                                            ._cashTargetIdTable(db)
                                            .id,
                                  )
                                  as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [];
                  },
                );
              },
        ),
      );
}

typedef $$TransactionsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TransactionsTable,
      TransactionRow,
      $$TransactionsTableFilterComposer,
      $$TransactionsTableOrderingComposer,
      $$TransactionsTableAnnotationComposer,
      $$TransactionsTableCreateCompanionBuilder,
      $$TransactionsTableUpdateCompanionBuilder,
      (TransactionRow, $$TransactionsTableReferences),
      TransactionRow,
      PrefetchHooks Function({
        bool accountId,
        bool holdingId,
        bool cashSourceId,
        bool cashTargetId,
      })
    >;
typedef $$PriceCacheTableCreateCompanionBuilder =
    PriceCacheCompanion Function({
      required String symbol,
      required String source,
      Value<String> name,
      required double price,
      Value<String> currency,
      Value<double?> prevClose,
      Value<double?> change,
      Value<double?> changePct,
      Value<DateTime> fetchedAt,
      Value<String?> quoteDate,
      Value<int> rowid,
    });
typedef $$PriceCacheTableUpdateCompanionBuilder =
    PriceCacheCompanion Function({
      Value<String> symbol,
      Value<String> source,
      Value<String> name,
      Value<double> price,
      Value<String> currency,
      Value<double?> prevClose,
      Value<double?> change,
      Value<double?> changePct,
      Value<DateTime> fetchedAt,
      Value<String?> quoteDate,
      Value<int> rowid,
    });

class $$PriceCacheTableFilterComposer
    extends Composer<_$AppDatabase, $PriceCacheTable> {
  $$PriceCacheTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get symbol => $composableBuilder(
    column: $table.symbol,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get price => $composableBuilder(
    column: $table.price,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get prevClose => $composableBuilder(
    column: $table.prevClose,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get change => $composableBuilder(
    column: $table.change,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get changePct => $composableBuilder(
    column: $table.changePct,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get quoteDate => $composableBuilder(
    column: $table.quoteDate,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PriceCacheTableOrderingComposer
    extends Composer<_$AppDatabase, $PriceCacheTable> {
  $$PriceCacheTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get symbol => $composableBuilder(
    column: $table.symbol,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get price => $composableBuilder(
    column: $table.price,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get prevClose => $composableBuilder(
    column: $table.prevClose,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get change => $composableBuilder(
    column: $table.change,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get changePct => $composableBuilder(
    column: $table.changePct,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get quoteDate => $composableBuilder(
    column: $table.quoteDate,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PriceCacheTableAnnotationComposer
    extends Composer<_$AppDatabase, $PriceCacheTable> {
  $$PriceCacheTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get symbol =>
      $composableBuilder(column: $table.symbol, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<double> get price =>
      $composableBuilder(column: $table.price, builder: (column) => column);

  GeneratedColumn<String> get currency =>
      $composableBuilder(column: $table.currency, builder: (column) => column);

  GeneratedColumn<double> get prevClose =>
      $composableBuilder(column: $table.prevClose, builder: (column) => column);

  GeneratedColumn<double> get change =>
      $composableBuilder(column: $table.change, builder: (column) => column);

  GeneratedColumn<double> get changePct =>
      $composableBuilder(column: $table.changePct, builder: (column) => column);

  GeneratedColumn<DateTime> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => column);

  GeneratedColumn<String> get quoteDate =>
      $composableBuilder(column: $table.quoteDate, builder: (column) => column);
}

class $$PriceCacheTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PriceCacheTable,
          PriceCacheRow,
          $$PriceCacheTableFilterComposer,
          $$PriceCacheTableOrderingComposer,
          $$PriceCacheTableAnnotationComposer,
          $$PriceCacheTableCreateCompanionBuilder,
          $$PriceCacheTableUpdateCompanionBuilder,
          (
            PriceCacheRow,
            BaseReferences<_$AppDatabase, $PriceCacheTable, PriceCacheRow>,
          ),
          PriceCacheRow,
          PrefetchHooks Function()
        > {
  $$PriceCacheTableTableManager(_$AppDatabase db, $PriceCacheTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PriceCacheTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PriceCacheTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PriceCacheTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> symbol = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<double> price = const Value.absent(),
                Value<String> currency = const Value.absent(),
                Value<double?> prevClose = const Value.absent(),
                Value<double?> change = const Value.absent(),
                Value<double?> changePct = const Value.absent(),
                Value<DateTime> fetchedAt = const Value.absent(),
                Value<String?> quoteDate = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PriceCacheCompanion(
                symbol: symbol,
                source: source,
                name: name,
                price: price,
                currency: currency,
                prevClose: prevClose,
                change: change,
                changePct: changePct,
                fetchedAt: fetchedAt,
                quoteDate: quoteDate,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String symbol,
                required String source,
                Value<String> name = const Value.absent(),
                required double price,
                Value<String> currency = const Value.absent(),
                Value<double?> prevClose = const Value.absent(),
                Value<double?> change = const Value.absent(),
                Value<double?> changePct = const Value.absent(),
                Value<DateTime> fetchedAt = const Value.absent(),
                Value<String?> quoteDate = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PriceCacheCompanion.insert(
                symbol: symbol,
                source: source,
                name: name,
                price: price,
                currency: currency,
                prevClose: prevClose,
                change: change,
                changePct: changePct,
                fetchedAt: fetchedAt,
                quoteDate: quoteDate,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PriceCacheTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PriceCacheTable,
      PriceCacheRow,
      $$PriceCacheTableFilterComposer,
      $$PriceCacheTableOrderingComposer,
      $$PriceCacheTableAnnotationComposer,
      $$PriceCacheTableCreateCompanionBuilder,
      $$PriceCacheTableUpdateCompanionBuilder,
      (
        PriceCacheRow,
        BaseReferences<_$AppDatabase, $PriceCacheTable, PriceCacheRow>,
      ),
      PriceCacheRow,
      PrefetchHooks Function()
    >;
typedef $$PriceHistoryTableCreateCompanionBuilder =
    PriceHistoryCompanion Function({
      required String source,
      required String symbol,
      required String date,
      required double close,
      Value<DateTime> fetchedAt,
      Value<int> rowid,
    });
typedef $$PriceHistoryTableUpdateCompanionBuilder =
    PriceHistoryCompanion Function({
      Value<String> source,
      Value<String> symbol,
      Value<String> date,
      Value<double> close,
      Value<DateTime> fetchedAt,
      Value<int> rowid,
    });

class $$PriceHistoryTableFilterComposer
    extends Composer<_$AppDatabase, $PriceHistoryTable> {
  $$PriceHistoryTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get symbol => $composableBuilder(
    column: $table.symbol,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get date => $composableBuilder(
    column: $table.date,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get close => $composableBuilder(
    column: $table.close,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PriceHistoryTableOrderingComposer
    extends Composer<_$AppDatabase, $PriceHistoryTable> {
  $$PriceHistoryTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get symbol => $composableBuilder(
    column: $table.symbol,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get date => $composableBuilder(
    column: $table.date,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get close => $composableBuilder(
    column: $table.close,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PriceHistoryTableAnnotationComposer
    extends Composer<_$AppDatabase, $PriceHistoryTable> {
  $$PriceHistoryTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get symbol =>
      $composableBuilder(column: $table.symbol, builder: (column) => column);

  GeneratedColumn<String> get date =>
      $composableBuilder(column: $table.date, builder: (column) => column);

  GeneratedColumn<double> get close =>
      $composableBuilder(column: $table.close, builder: (column) => column);

  GeneratedColumn<DateTime> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => column);
}

class $$PriceHistoryTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PriceHistoryTable,
          PriceHistoryRow,
          $$PriceHistoryTableFilterComposer,
          $$PriceHistoryTableOrderingComposer,
          $$PriceHistoryTableAnnotationComposer,
          $$PriceHistoryTableCreateCompanionBuilder,
          $$PriceHistoryTableUpdateCompanionBuilder,
          (
            PriceHistoryRow,
            BaseReferences<_$AppDatabase, $PriceHistoryTable, PriceHistoryRow>,
          ),
          PriceHistoryRow,
          PrefetchHooks Function()
        > {
  $$PriceHistoryTableTableManager(_$AppDatabase db, $PriceHistoryTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PriceHistoryTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PriceHistoryTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PriceHistoryTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> source = const Value.absent(),
                Value<String> symbol = const Value.absent(),
                Value<String> date = const Value.absent(),
                Value<double> close = const Value.absent(),
                Value<DateTime> fetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PriceHistoryCompanion(
                source: source,
                symbol: symbol,
                date: date,
                close: close,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String source,
                required String symbol,
                required String date,
                required double close,
                Value<DateTime> fetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PriceHistoryCompanion.insert(
                source: source,
                symbol: symbol,
                date: date,
                close: close,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PriceHistoryTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PriceHistoryTable,
      PriceHistoryRow,
      $$PriceHistoryTableFilterComposer,
      $$PriceHistoryTableOrderingComposer,
      $$PriceHistoryTableAnnotationComposer,
      $$PriceHistoryTableCreateCompanionBuilder,
      $$PriceHistoryTableUpdateCompanionBuilder,
      (
        PriceHistoryRow,
        BaseReferences<_$AppDatabase, $PriceHistoryTable, PriceHistoryRow>,
      ),
      PriceHistoryRow,
      PrefetchHooks Function()
    >;
typedef $$FxHistoryTableCreateCompanionBuilder =
    FxHistoryCompanion Function({
      required String currency,
      required String date,
      required double cnyRate,
      Value<DateTime> fetchedAt,
      Value<int> rowid,
    });
typedef $$FxHistoryTableUpdateCompanionBuilder =
    FxHistoryCompanion Function({
      Value<String> currency,
      Value<String> date,
      Value<double> cnyRate,
      Value<DateTime> fetchedAt,
      Value<int> rowid,
    });

class $$FxHistoryTableFilterComposer
    extends Composer<_$AppDatabase, $FxHistoryTable> {
  $$FxHistoryTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get date => $composableBuilder(
    column: $table.date,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get cnyRate => $composableBuilder(
    column: $table.cnyRate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$FxHistoryTableOrderingComposer
    extends Composer<_$AppDatabase, $FxHistoryTable> {
  $$FxHistoryTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get date => $composableBuilder(
    column: $table.date,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get cnyRate => $composableBuilder(
    column: $table.cnyRate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$FxHistoryTableAnnotationComposer
    extends Composer<_$AppDatabase, $FxHistoryTable> {
  $$FxHistoryTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get currency =>
      $composableBuilder(column: $table.currency, builder: (column) => column);

  GeneratedColumn<String> get date =>
      $composableBuilder(column: $table.date, builder: (column) => column);

  GeneratedColumn<double> get cnyRate =>
      $composableBuilder(column: $table.cnyRate, builder: (column) => column);

  GeneratedColumn<DateTime> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => column);
}

class $$FxHistoryTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $FxHistoryTable,
          FxHistoryRow,
          $$FxHistoryTableFilterComposer,
          $$FxHistoryTableOrderingComposer,
          $$FxHistoryTableAnnotationComposer,
          $$FxHistoryTableCreateCompanionBuilder,
          $$FxHistoryTableUpdateCompanionBuilder,
          (
            FxHistoryRow,
            BaseReferences<_$AppDatabase, $FxHistoryTable, FxHistoryRow>,
          ),
          FxHistoryRow,
          PrefetchHooks Function()
        > {
  $$FxHistoryTableTableManager(_$AppDatabase db, $FxHistoryTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$FxHistoryTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$FxHistoryTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$FxHistoryTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> currency = const Value.absent(),
                Value<String> date = const Value.absent(),
                Value<double> cnyRate = const Value.absent(),
                Value<DateTime> fetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FxHistoryCompanion(
                currency: currency,
                date: date,
                cnyRate: cnyRate,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String currency,
                required String date,
                required double cnyRate,
                Value<DateTime> fetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FxHistoryCompanion.insert(
                currency: currency,
                date: date,
                cnyRate: cnyRate,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$FxHistoryTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $FxHistoryTable,
      FxHistoryRow,
      $$FxHistoryTableFilterComposer,
      $$FxHistoryTableOrderingComposer,
      $$FxHistoryTableAnnotationComposer,
      $$FxHistoryTableCreateCompanionBuilder,
      $$FxHistoryTableUpdateCompanionBuilder,
      (
        FxHistoryRow,
        BaseReferences<_$AppDatabase, $FxHistoryTable, FxHistoryRow>,
      ),
      FxHistoryRow,
      PrefetchHooks Function()
    >;
typedef $$SnapshotsTableCreateCompanionBuilder =
    SnapshotsCompanion Function({
      required String date,
      Value<String> currency,
      required double totalValue,
      required double totalCost,
      Value<double> liabilities,
      Value<String?> holdingValues,
      Value<double?> realizedProfit,
      Value<double?> profitAdjustment,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });
typedef $$SnapshotsTableUpdateCompanionBuilder =
    SnapshotsCompanion Function({
      Value<String> date,
      Value<String> currency,
      Value<double> totalValue,
      Value<double> totalCost,
      Value<double> liabilities,
      Value<String?> holdingValues,
      Value<double?> realizedProfit,
      Value<double?> profitAdjustment,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

class $$SnapshotsTableFilterComposer
    extends Composer<_$AppDatabase, $SnapshotsTable> {
  $$SnapshotsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get date => $composableBuilder(
    column: $table.date,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get totalValue => $composableBuilder(
    column: $table.totalValue,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get totalCost => $composableBuilder(
    column: $table.totalCost,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get liabilities => $composableBuilder(
    column: $table.liabilities,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get holdingValues => $composableBuilder(
    column: $table.holdingValues,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get realizedProfit => $composableBuilder(
    column: $table.realizedProfit,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get profitAdjustment => $composableBuilder(
    column: $table.profitAdjustment,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SnapshotsTableOrderingComposer
    extends Composer<_$AppDatabase, $SnapshotsTable> {
  $$SnapshotsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get date => $composableBuilder(
    column: $table.date,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get currency => $composableBuilder(
    column: $table.currency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get totalValue => $composableBuilder(
    column: $table.totalValue,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get totalCost => $composableBuilder(
    column: $table.totalCost,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get liabilities => $composableBuilder(
    column: $table.liabilities,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get holdingValues => $composableBuilder(
    column: $table.holdingValues,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get realizedProfit => $composableBuilder(
    column: $table.realizedProfit,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get profitAdjustment => $composableBuilder(
    column: $table.profitAdjustment,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SnapshotsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SnapshotsTable> {
  $$SnapshotsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get date =>
      $composableBuilder(column: $table.date, builder: (column) => column);

  GeneratedColumn<String> get currency =>
      $composableBuilder(column: $table.currency, builder: (column) => column);

  GeneratedColumn<double> get totalValue => $composableBuilder(
    column: $table.totalValue,
    builder: (column) => column,
  );

  GeneratedColumn<double> get totalCost =>
      $composableBuilder(column: $table.totalCost, builder: (column) => column);

  GeneratedColumn<double> get liabilities => $composableBuilder(
    column: $table.liabilities,
    builder: (column) => column,
  );

  GeneratedColumn<String> get holdingValues => $composableBuilder(
    column: $table.holdingValues,
    builder: (column) => column,
  );

  GeneratedColumn<double> get realizedProfit => $composableBuilder(
    column: $table.realizedProfit,
    builder: (column) => column,
  );

  GeneratedColumn<double> get profitAdjustment => $composableBuilder(
    column: $table.profitAdjustment,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$SnapshotsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SnapshotsTable,
          SnapshotRow,
          $$SnapshotsTableFilterComposer,
          $$SnapshotsTableOrderingComposer,
          $$SnapshotsTableAnnotationComposer,
          $$SnapshotsTableCreateCompanionBuilder,
          $$SnapshotsTableUpdateCompanionBuilder,
          (
            SnapshotRow,
            BaseReferences<_$AppDatabase, $SnapshotsTable, SnapshotRow>,
          ),
          SnapshotRow,
          PrefetchHooks Function()
        > {
  $$SnapshotsTableTableManager(_$AppDatabase db, $SnapshotsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SnapshotsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SnapshotsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SnapshotsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> date = const Value.absent(),
                Value<String> currency = const Value.absent(),
                Value<double> totalValue = const Value.absent(),
                Value<double> totalCost = const Value.absent(),
                Value<double> liabilities = const Value.absent(),
                Value<String?> holdingValues = const Value.absent(),
                Value<double?> realizedProfit = const Value.absent(),
                Value<double?> profitAdjustment = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SnapshotsCompanion(
                date: date,
                currency: currency,
                totalValue: totalValue,
                totalCost: totalCost,
                liabilities: liabilities,
                holdingValues: holdingValues,
                realizedProfit: realizedProfit,
                profitAdjustment: profitAdjustment,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String date,
                Value<String> currency = const Value.absent(),
                required double totalValue,
                required double totalCost,
                Value<double> liabilities = const Value.absent(),
                Value<String?> holdingValues = const Value.absent(),
                Value<double?> realizedProfit = const Value.absent(),
                Value<double?> profitAdjustment = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SnapshotsCompanion.insert(
                date: date,
                currency: currency,
                totalValue: totalValue,
                totalCost: totalCost,
                liabilities: liabilities,
                holdingValues: holdingValues,
                realizedProfit: realizedProfit,
                profitAdjustment: profitAdjustment,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SnapshotsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SnapshotsTable,
      SnapshotRow,
      $$SnapshotsTableFilterComposer,
      $$SnapshotsTableOrderingComposer,
      $$SnapshotsTableAnnotationComposer,
      $$SnapshotsTableCreateCompanionBuilder,
      $$SnapshotsTableUpdateCompanionBuilder,
      (
        SnapshotRow,
        BaseReferences<_$AppDatabase, $SnapshotsTable, SnapshotRow>,
      ),
      SnapshotRow,
      PrefetchHooks Function()
    >;
typedef $$AlertRulesTableCreateCompanionBuilder =
    AlertRulesCompanion Function({
      Value<int> id,
      Value<String?> uuid,
      required String type,
      required String name,
      Value<String> params,
      Value<bool> enabled,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
    });
typedef $$AlertRulesTableUpdateCompanionBuilder =
    AlertRulesCompanion Function({
      Value<int> id,
      Value<String?> uuid,
      Value<String> type,
      Value<String> name,
      Value<String> params,
      Value<bool> enabled,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
    });

final class $$AlertRulesTableReferences
    extends BaseReferences<_$AppDatabase, $AlertRulesTable, AlertRuleRow> {
  $$AlertRulesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$AlertEventsTable, List<AlertEventRow>>
  _alertEventsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.alertEvents,
    aliasName: 'alert_rules__id__alert_events__rule_id',
  );

  $$AlertEventsTableProcessedTableManager get alertEventsRefs {
    final manager = $$AlertEventsTableTableManager(
      $_db,
      $_db.alertEvents,
    ).filter((f) => f.ruleId.id.sqlEquals($_itemColumn<int>('id')!));

    final cache = $_typedResult.readTableOrNull(_alertEventsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$AlertRulesTableFilterComposer
    extends Composer<_$AppDatabase, $AlertRulesTable> {
  $$AlertRulesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get params => $composableBuilder(
    column: $table.params,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get enabled => $composableBuilder(
    column: $table.enabled,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> alertEventsRefs(
    Expression<bool> Function($$AlertEventsTableFilterComposer f) f,
  ) {
    final $$AlertEventsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.alertEvents,
      getReferencedColumn: (t) => t.ruleId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AlertEventsTableFilterComposer(
            $db: $db,
            $table: $db.alertEvents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AlertRulesTableOrderingComposer
    extends Composer<_$AppDatabase, $AlertRulesTable> {
  $$AlertRulesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get params => $composableBuilder(
    column: $table.params,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get enabled => $composableBuilder(
    column: $table.enabled,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AlertRulesTableAnnotationComposer
    extends Composer<_$AppDatabase, $AlertRulesTable> {
  $$AlertRulesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get uuid =>
      $composableBuilder(column: $table.uuid, builder: (column) => column);

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get params =>
      $composableBuilder(column: $table.params, builder: (column) => column);

  GeneratedColumn<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  Expression<T> alertEventsRefs<T extends Object>(
    Expression<T> Function($$AlertEventsTableAnnotationComposer a) f,
  ) {
    final $$AlertEventsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.alertEvents,
      getReferencedColumn: (t) => t.ruleId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AlertEventsTableAnnotationComposer(
            $db: $db,
            $table: $db.alertEvents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AlertRulesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AlertRulesTable,
          AlertRuleRow,
          $$AlertRulesTableFilterComposer,
          $$AlertRulesTableOrderingComposer,
          $$AlertRulesTableAnnotationComposer,
          $$AlertRulesTableCreateCompanionBuilder,
          $$AlertRulesTableUpdateCompanionBuilder,
          (AlertRuleRow, $$AlertRulesTableReferences),
          AlertRuleRow,
          PrefetchHooks Function({bool alertEventsRefs})
        > {
  $$AlertRulesTableTableManager(_$AppDatabase db, $AlertRulesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AlertRulesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AlertRulesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AlertRulesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> uuid = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> params = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => AlertRulesCompanion(
                id: id,
                uuid: uuid,
                type: type,
                name: name,
                params: params,
                enabled: enabled,
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> uuid = const Value.absent(),
                required String type,
                required String name,
                Value<String> params = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => AlertRulesCompanion.insert(
                id: id,
                uuid: uuid,
                type: type,
                name: name,
                params: params,
                enabled: enabled,
                createdAt: createdAt,
                updatedAt: updatedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$AlertRulesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({alertEventsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (alertEventsRefs) db.alertEvents],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (alertEventsRefs)
                    await $_getPrefetchedData<
                      AlertRuleRow,
                      $AlertRulesTable,
                      AlertEventRow
                    >(
                      currentTable: table,
                      referencedTable: $$AlertRulesTableReferences
                          ._alertEventsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$AlertRulesTableReferences(
                            db,
                            table,
                            p0,
                          ).alertEventsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) =>
                          referencedItems.where((e) => e.ruleId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$AlertRulesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AlertRulesTable,
      AlertRuleRow,
      $$AlertRulesTableFilterComposer,
      $$AlertRulesTableOrderingComposer,
      $$AlertRulesTableAnnotationComposer,
      $$AlertRulesTableCreateCompanionBuilder,
      $$AlertRulesTableUpdateCompanionBuilder,
      (AlertRuleRow, $$AlertRulesTableReferences),
      AlertRuleRow,
      PrefetchHooks Function({bool alertEventsRefs})
    >;
typedef $$AlertEventsTableCreateCompanionBuilder =
    AlertEventsCompanion Function({
      Value<int> id,
      required int ruleId,
      required String title,
      required String message,
      Value<DateTime> triggeredAt,
    });
typedef $$AlertEventsTableUpdateCompanionBuilder =
    AlertEventsCompanion Function({
      Value<int> id,
      Value<int> ruleId,
      Value<String> title,
      Value<String> message,
      Value<DateTime> triggeredAt,
    });

final class $$AlertEventsTableReferences
    extends BaseReferences<_$AppDatabase, $AlertEventsTable, AlertEventRow> {
  $$AlertEventsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AlertRulesTable _ruleIdTable(_$AppDatabase db) =>
      db.alertRules.createAlias('alert_events__rule_id__alert_rules__id');

  $$AlertRulesTableProcessedTableManager get ruleId {
    final $_column = $_itemColumn<int>('rule_id')!;

    final manager = $$AlertRulesTableTableManager(
      $_db,
      $_db.alertRules,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_ruleIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$AlertEventsTableFilterComposer
    extends Composer<_$AppDatabase, $AlertEventsTable> {
  $$AlertEventsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get message => $composableBuilder(
    column: $table.message,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get triggeredAt => $composableBuilder(
    column: $table.triggeredAt,
    builder: (column) => ColumnFilters(column),
  );

  $$AlertRulesTableFilterComposer get ruleId {
    final $$AlertRulesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ruleId,
      referencedTable: $db.alertRules,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AlertRulesTableFilterComposer(
            $db: $db,
            $table: $db.alertRules,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AlertEventsTableOrderingComposer
    extends Composer<_$AppDatabase, $AlertEventsTable> {
  $$AlertEventsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get message => $composableBuilder(
    column: $table.message,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get triggeredAt => $composableBuilder(
    column: $table.triggeredAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$AlertRulesTableOrderingComposer get ruleId {
    final $$AlertRulesTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ruleId,
      referencedTable: $db.alertRules,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AlertRulesTableOrderingComposer(
            $db: $db,
            $table: $db.alertRules,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AlertEventsTableAnnotationComposer
    extends Composer<_$AppDatabase, $AlertEventsTable> {
  $$AlertEventsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get message =>
      $composableBuilder(column: $table.message, builder: (column) => column);

  GeneratedColumn<DateTime> get triggeredAt => $composableBuilder(
    column: $table.triggeredAt,
    builder: (column) => column,
  );

  $$AlertRulesTableAnnotationComposer get ruleId {
    final $$AlertRulesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ruleId,
      referencedTable: $db.alertRules,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$AlertRulesTableAnnotationComposer(
            $db: $db,
            $table: $db.alertRules,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AlertEventsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AlertEventsTable,
          AlertEventRow,
          $$AlertEventsTableFilterComposer,
          $$AlertEventsTableOrderingComposer,
          $$AlertEventsTableAnnotationComposer,
          $$AlertEventsTableCreateCompanionBuilder,
          $$AlertEventsTableUpdateCompanionBuilder,
          (AlertEventRow, $$AlertEventsTableReferences),
          AlertEventRow,
          PrefetchHooks Function({bool ruleId})
        > {
  $$AlertEventsTableTableManager(_$AppDatabase db, $AlertEventsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AlertEventsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AlertEventsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AlertEventsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> ruleId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> message = const Value.absent(),
                Value<DateTime> triggeredAt = const Value.absent(),
              }) => AlertEventsCompanion(
                id: id,
                ruleId: ruleId,
                title: title,
                message: message,
                triggeredAt: triggeredAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int ruleId,
                required String title,
                required String message,
                Value<DateTime> triggeredAt = const Value.absent(),
              }) => AlertEventsCompanion.insert(
                id: id,
                ruleId: ruleId,
                title: title,
                message: message,
                triggeredAt: triggeredAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$AlertEventsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({ruleId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (ruleId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.ruleId,
                                referencedTable: $$AlertEventsTableReferences
                                    ._ruleIdTable(db),
                                referencedColumn: $$AlertEventsTableReferences
                                    ._ruleIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$AlertEventsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AlertEventsTable,
      AlertEventRow,
      $$AlertEventsTableFilterComposer,
      $$AlertEventsTableOrderingComposer,
      $$AlertEventsTableAnnotationComposer,
      $$AlertEventsTableCreateCompanionBuilder,
      $$AlertEventsTableUpdateCompanionBuilder,
      (AlertEventRow, $$AlertEventsTableReferences),
      AlertEventRow,
      PrefetchHooks Function({bool ruleId})
    >;
typedef $$SettingsTableCreateCompanionBuilder =
    SettingsCompanion Function({
      required String key,
      Value<String> value,
      Value<int> rowid,
    });
typedef $$SettingsTableUpdateCompanionBuilder =
    SettingsCompanion Function({
      Value<String> key,
      Value<String> value,
      Value<int> rowid,
    });

class $$SettingsTableFilterComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SettingsTableOrderingComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SettingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$SettingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SettingsTable,
          SettingRow,
          $$SettingsTableFilterComposer,
          $$SettingsTableOrderingComposer,
          $$SettingsTableAnnotationComposer,
          $$SettingsTableCreateCompanionBuilder,
          $$SettingsTableUpdateCompanionBuilder,
          (
            SettingRow,
            BaseReferences<_$AppDatabase, $SettingsTable, SettingRow>,
          ),
          SettingRow,
          PrefetchHooks Function()
        > {
  $$SettingsTableTableManager(_$AppDatabase db, $SettingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SettingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SettingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SettingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> key = const Value.absent(),
                Value<String> value = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SettingsCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String key,
                Value<String> value = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SettingsCompanion.insert(
                key: key,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SettingsTable,
      SettingRow,
      $$SettingsTableFilterComposer,
      $$SettingsTableOrderingComposer,
      $$SettingsTableAnnotationComposer,
      $$SettingsTableCreateCompanionBuilder,
      $$SettingsTableUpdateCompanionBuilder,
      (SettingRow, BaseReferences<_$AppDatabase, $SettingsTable, SettingRow>),
      SettingRow,
      PrefetchHooks Function()
    >;
typedef $$SyncTombstonesTableCreateCompanionBuilder =
    SyncTombstonesCompanion Function({
      required String table,
      required String rowKey,
      Value<DateTime> deletedAt,
      Value<int> rowid,
    });
typedef $$SyncTombstonesTableUpdateCompanionBuilder =
    SyncTombstonesCompanion Function({
      Value<String> table,
      Value<String> rowKey,
      Value<DateTime> deletedAt,
      Value<int> rowid,
    });

class $$SyncTombstonesTableFilterComposer
    extends Composer<_$AppDatabase, $SyncTombstonesTable> {
  $$SyncTombstonesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get table => $composableBuilder(
    column: $table.table,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rowKey => $composableBuilder(
    column: $table.rowKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncTombstonesTableOrderingComposer
    extends Composer<_$AppDatabase, $SyncTombstonesTable> {
  $$SyncTombstonesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get table => $composableBuilder(
    column: $table.table,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rowKey => $composableBuilder(
    column: $table.rowKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncTombstonesTableAnnotationComposer
    extends Composer<_$AppDatabase, $SyncTombstonesTable> {
  $$SyncTombstonesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get table =>
      $composableBuilder(column: $table.table, builder: (column) => column);

  GeneratedColumn<String> get rowKey =>
      $composableBuilder(column: $table.rowKey, builder: (column) => column);

  GeneratedColumn<DateTime> get deletedAt =>
      $composableBuilder(column: $table.deletedAt, builder: (column) => column);
}

class $$SyncTombstonesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SyncTombstonesTable,
          SyncTombstoneRow,
          $$SyncTombstonesTableFilterComposer,
          $$SyncTombstonesTableOrderingComposer,
          $$SyncTombstonesTableAnnotationComposer,
          $$SyncTombstonesTableCreateCompanionBuilder,
          $$SyncTombstonesTableUpdateCompanionBuilder,
          (
            SyncTombstoneRow,
            BaseReferences<
              _$AppDatabase,
              $SyncTombstonesTable,
              SyncTombstoneRow
            >,
          ),
          SyncTombstoneRow,
          PrefetchHooks Function()
        > {
  $$SyncTombstonesTableTableManager(
    _$AppDatabase db,
    $SyncTombstonesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncTombstonesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncTombstonesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncTombstonesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> table = const Value.absent(),
                Value<String> rowKey = const Value.absent(),
                Value<DateTime> deletedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncTombstonesCompanion(
                table: table,
                rowKey: rowKey,
                deletedAt: deletedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String table,
                required String rowKey,
                Value<DateTime> deletedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncTombstonesCompanion.insert(
                table: table,
                rowKey: rowKey,
                deletedAt: deletedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncTombstonesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SyncTombstonesTable,
      SyncTombstoneRow,
      $$SyncTombstonesTableFilterComposer,
      $$SyncTombstonesTableOrderingComposer,
      $$SyncTombstonesTableAnnotationComposer,
      $$SyncTombstonesTableCreateCompanionBuilder,
      $$SyncTombstonesTableUpdateCompanionBuilder,
      (
        SyncTombstoneRow,
        BaseReferences<_$AppDatabase, $SyncTombstonesTable, SyncTombstoneRow>,
      ),
      SyncTombstoneRow,
      PrefetchHooks Function()
    >;
typedef $$LedgerEventsTableCreateCompanionBuilder =
    LedgerEventsCompanion Function({
      required String eventId,
      required String entityTable,
      required String entityUuid,
      required String op,
      Value<String> payload,
      required String hlc,
      required String deviceId,
      Value<DateTime> createdAt,
      Value<bool> synced,
      Value<int> rowid,
    });
typedef $$LedgerEventsTableUpdateCompanionBuilder =
    LedgerEventsCompanion Function({
      Value<String> eventId,
      Value<String> entityTable,
      Value<String> entityUuid,
      Value<String> op,
      Value<String> payload,
      Value<String> hlc,
      Value<String> deviceId,
      Value<DateTime> createdAt,
      Value<bool> synced,
      Value<int> rowid,
    });

class $$LedgerEventsTableFilterComposer
    extends Composer<_$AppDatabase, $LedgerEventsTable> {
  $$LedgerEventsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get eventId => $composableBuilder(
    column: $table.eventId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get entityTable => $composableBuilder(
    column: $table.entityTable,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get entityUuid => $composableBuilder(
    column: $table.entityUuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get op => $composableBuilder(
    column: $table.op,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get hlc => $composableBuilder(
    column: $table.hlc,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get synced => $composableBuilder(
    column: $table.synced,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LedgerEventsTableOrderingComposer
    extends Composer<_$AppDatabase, $LedgerEventsTable> {
  $$LedgerEventsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get eventId => $composableBuilder(
    column: $table.eventId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get entityTable => $composableBuilder(
    column: $table.entityTable,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get entityUuid => $composableBuilder(
    column: $table.entityUuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get op => $composableBuilder(
    column: $table.op,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get hlc => $composableBuilder(
    column: $table.hlc,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get synced => $composableBuilder(
    column: $table.synced,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LedgerEventsTableAnnotationComposer
    extends Composer<_$AppDatabase, $LedgerEventsTable> {
  $$LedgerEventsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get eventId =>
      $composableBuilder(column: $table.eventId, builder: (column) => column);

  GeneratedColumn<String> get entityTable => $composableBuilder(
    column: $table.entityTable,
    builder: (column) => column,
  );

  GeneratedColumn<String> get entityUuid => $composableBuilder(
    column: $table.entityUuid,
    builder: (column) => column,
  );

  GeneratedColumn<String> get op =>
      $composableBuilder(column: $table.op, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<String> get hlc =>
      $composableBuilder(column: $table.hlc, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<bool> get synced =>
      $composableBuilder(column: $table.synced, builder: (column) => column);
}

class $$LedgerEventsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LedgerEventsTable,
          LedgerEventRow,
          $$LedgerEventsTableFilterComposer,
          $$LedgerEventsTableOrderingComposer,
          $$LedgerEventsTableAnnotationComposer,
          $$LedgerEventsTableCreateCompanionBuilder,
          $$LedgerEventsTableUpdateCompanionBuilder,
          (
            LedgerEventRow,
            BaseReferences<_$AppDatabase, $LedgerEventsTable, LedgerEventRow>,
          ),
          LedgerEventRow,
          PrefetchHooks Function()
        > {
  $$LedgerEventsTableTableManager(_$AppDatabase db, $LedgerEventsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LedgerEventsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LedgerEventsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LedgerEventsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> eventId = const Value.absent(),
                Value<String> entityTable = const Value.absent(),
                Value<String> entityUuid = const Value.absent(),
                Value<String> op = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<String> hlc = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<bool> synced = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LedgerEventsCompanion(
                eventId: eventId,
                entityTable: entityTable,
                entityUuid: entityUuid,
                op: op,
                payload: payload,
                hlc: hlc,
                deviceId: deviceId,
                createdAt: createdAt,
                synced: synced,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String eventId,
                required String entityTable,
                required String entityUuid,
                required String op,
                Value<String> payload = const Value.absent(),
                required String hlc,
                required String deviceId,
                Value<DateTime> createdAt = const Value.absent(),
                Value<bool> synced = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LedgerEventsCompanion.insert(
                eventId: eventId,
                entityTable: entityTable,
                entityUuid: entityUuid,
                op: op,
                payload: payload,
                hlc: hlc,
                deviceId: deviceId,
                createdAt: createdAt,
                synced: synced,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LedgerEventsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LedgerEventsTable,
      LedgerEventRow,
      $$LedgerEventsTableFilterComposer,
      $$LedgerEventsTableOrderingComposer,
      $$LedgerEventsTableAnnotationComposer,
      $$LedgerEventsTableCreateCompanionBuilder,
      $$LedgerEventsTableUpdateCompanionBuilder,
      (
        LedgerEventRow,
        BaseReferences<_$AppDatabase, $LedgerEventsTable, LedgerEventRow>,
      ),
      LedgerEventRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$AccountsTableTableManager get accounts =>
      $$AccountsTableTableManager(_db, _db.accounts);
  $$InstrumentsTableTableManager get instruments =>
      $$InstrumentsTableTableManager(_db, _db.instruments);
  $$HoldingsTableTableManager get holdings =>
      $$HoldingsTableTableManager(_db, _db.holdings);
  $$TransactionsTableTableManager get transactions =>
      $$TransactionsTableTableManager(_db, _db.transactions);
  $$PriceCacheTableTableManager get priceCache =>
      $$PriceCacheTableTableManager(_db, _db.priceCache);
  $$PriceHistoryTableTableManager get priceHistory =>
      $$PriceHistoryTableTableManager(_db, _db.priceHistory);
  $$FxHistoryTableTableManager get fxHistory =>
      $$FxHistoryTableTableManager(_db, _db.fxHistory);
  $$SnapshotsTableTableManager get snapshots =>
      $$SnapshotsTableTableManager(_db, _db.snapshots);
  $$AlertRulesTableTableManager get alertRules =>
      $$AlertRulesTableTableManager(_db, _db.alertRules);
  $$AlertEventsTableTableManager get alertEvents =>
      $$AlertEventsTableTableManager(_db, _db.alertEvents);
  $$SettingsTableTableManager get settings =>
      $$SettingsTableTableManager(_db, _db.settings);
  $$SyncTombstonesTableTableManager get syncTombstones =>
      $$SyncTombstonesTableTableManager(_db, _db.syncTombstones);
  $$LedgerEventsTableTableManager get ledgerEvents =>
      $$LedgerEventsTableTableManager(_db, _db.ledgerEvents);
}
