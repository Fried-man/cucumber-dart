/// Generates and checks the public API of the three packages.
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/file_system/file_system.dart' show ResourceProvider;

/// Sorted public namespaces and signatures indexed by package-qualified name.
typedef ApiSnapshot = Map<String, Map<String, List<String>>>;

/// Run at the workspace root, after resolving both workspaces.
Future<void> main(List<String> args) async {
  if (args.isNotEmpty && (args.length != 1 || args.single != '--update')) {
    throw ArgumentError('Usage: dart run tool/public_api.dart [--update]');
  }
  final inputs = <String, String>{};
  for (final package in ['cucumber_core', 'cucumber', 'cucumber_flutter']) {
    final directory = Directory('packages/$package/lib');
    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      final name = file.uri.path.substring(directory.uri.path.length);
      if (name.startsWith('src/') || !name.endsWith('.dart')) continue;
      inputs['package:$package/$name'] = file.absolute.uri.toFilePath();
    }
  }
  final snapshot = await publicApi(inputs);
  final file = File('docs/public-api.json');
  final json = '${const JsonEncoder.withIndent('  ').convert(snapshot)}\n';
  if (args.isNotEmpty) {
    file.writeAsStringSync(json);
  } else if (!file.existsSync() ||
      file.readAsStringSync().replaceAll('\r\n', '\n') != json) {
    stderr.writeln(
      'Public API changed. Review the diff after running '
      'dart run tool/public_api.dart --update',
    );
    exitCode = 1;
    return;
  }
  stdout.writeln(
    '${inputs.length} libraries, '
    '${snapshot['declarations']!.length} public declarations.',
  );
}

/// Resolves the actual namespaces so show, hide and transitive exports count.
Future<ApiSnapshot> publicApi(
  Map<String, String> inputs, {
  ResourceProvider? resourceProvider,
}) async {
  final libraries = SplayTreeMap<String, List<String>>();
  final declarations = SplayTreeMap<String, List<String>>();
  final contexts = AnalysisContextCollection(
    includedPaths: inputs.values.toList(),
    resourceProvider: resourceProvider,
  );
  try {
    for (final MapEntry(key: library, value: path) in inputs.entries) {
      final session = contexts.contextFor(path).currentSession;
      final result = await session.getResolvedLibrary(path);
      if (result is! ResolvedLibraryResult) {
        throw StateError('Cannot resolve $library');
      }
      final exports = libraries[library] = [];
      for (final entry
          in result.element.exportNamespace.definedNames2.entries) {
        final element = entry.value.nonSynthetic;
        if (!_public(element)) continue;
        final key = _id(element);
        exports.add('${entry.key}: $key');
        final signature = _declaration(element);
        final existing = declarations.putIfAbsent(key, () => signature);
        if (existing.join('\n') != signature.join('\n')) {
          throw StateError('Inconsistent public declaration: $key in $library');
        }
      }
      exports.sort();
      if (exports.isEmpty) throw StateError('Empty public library: $library');
    }
  } finally {
    await contexts.dispose();
  }
  return {'libraries': libraries, 'declarations': declarations};
}

bool _public(Element e) => e.isPublic && !e.metadata.hasInternal;

String _id(Element element) {
  final uri = element.library!.uri;
  // A change of implementation file within a package is private.
  final owner = uri.scheme == 'package' ? uri.pathSegments.first : '$uri';
  return owner == 'dart:core'
      ? element.displayName
      : '$owner.${element.displayName}';
}

String _arguments(List<DartType> types) =>
    types.isEmpty ? '' : '<${types.map(_type).join(', ')}>';

String _type(DartType type) {
  final suffix = type.nullabilitySuffix == NullabilitySuffix.question
      ? '?'
      : '';
  final alias = type.alias;
  if (alias != null) {
    return '${_id(alias.element)}${_arguments(alias.typeArguments)}$suffix';
  }
  return switch (type) {
    InterfaceType() =>
      '${_id(type.element)}${_arguments(type.typeArguments)}$suffix',
    FunctionType() =>
      '${_type(type.returnType)} Function${_bounds(type.typeParameters)}'
          '${_parameters(type.formalParameters)}$suffix',
    RecordType() => '${_record(type)}$suffix',
    TypeParameterType() ||
    DynamicType() ||
    VoidType() ||
    NeverType() => type.getDisplayString(),
    _ => throw StateError('Unresolved or unsupported type: $type'),
  };
}

String _record(RecordType type) {
  final fields = [
    for (final field in type.positionalFields) _type(field.type),
    if (type.namedFields.isNotEmpty)
      '{${type.namedFields.map((f) => '${_type(f.type)} ${f.name}').join(', ')}}',
  ];
  final trailing = fields.length == 1 && type.namedFields.isEmpty ? ',' : '';
  return '(${fields.join(', ')}$trailing)';
}

String _bounds(List<TypeParameterElement> parameters) {
  if (parameters.isEmpty) return '';
  final bounds = [
    for (final p in parameters)
      if (p.bound case final bound?)
        '${p.displayName} extends ${_type(bound)}'
      else
        p.displayName,
  ];
  return '<${bounds.join(', ')}>';
}

String _parameters(List<FormalParameterElement> parameters) {
  final positional = <String>[];
  final optional = <String>[];
  final named = <String>[];
  for (final p in parameters) {
    final parameter = [
      if (p.isRequiredNamed) 'required',
      if (p.isCovariant) 'covariant',
      _type(p.type),
      ?p.name,
      if (p.defaultValueCode case final value?) '= $value',
    ].join(' ');
    if (p.isNamed) {
      named.add(parameter);
    } else if (p.isOptional) {
      optional.add(parameter);
    } else {
      positional.add(parameter);
    }
  }
  named.sort();
  if (optional.isNotEmpty) positional.add('[${optional.join(', ')}]');
  if (named.isNotEmpty) positional.add('{${named.join(', ')}}');
  return '(${positional.join(', ')})';
}

String _annotations(Element e) => [
  if (e.metadata.hasDeprecated) '@deprecated ',
  if (e.metadata.hasOptionalTypeArgs) '@optionalTypeArgs ',
].join();

List<String> _declaration(Element e) {
  if (e is TypeAliasElement) {
    return [
      '${_annotations(e)}typedef ${e.displayName}${_bounds(e.typeParameters)} = ${_type(e.aliasedType)}',
    ];
  }
  if (e is ExtensionElement) {
    final members = <Element>[
      ...e.fields.where((f) => !f.isOriginGetterSetter),
      ...e.getters.where((g) => g.isOriginDeclaration),
      ...e.setters.where((s) => s.isOriginDeclaration),
      ...e.methods,
    ];
    return [
      '${_annotations(e)}extension ${e.displayName}${_bounds(e.typeParameters)} on ${_type(e.extendedType)}',
      ...(members.where(_public).map(_member).toList()..sort()),
    ];
  }
  if (e is! InterfaceElement) return [_member(e)];
  final header = [
    if (e is ClassElement) ...[
      if (e.isAbstract && !e.isSealed) 'abstract',
      if (e.isSealed) 'sealed',
      if (e.isBase) 'base',
      if (e.isInterface) 'interface',
      if (e.isFinal) 'final',
      if (e.isMixinClass) 'mixin',
      'class',
    ] else if (e is EnumElement)
      'enum'
    else
      throw StateError('Unsupported public type: $e'),
    '${e.displayName}${_bounds(e.typeParameters)}',
    if (e.supertype case final parent? when !parent.isDartCoreObject)
      'extends ${_type(parent)}',
    if (e.mixins.isNotEmpty) 'with ${e.mixins.map(_type).join(', ')}',
    if (e.interfaces.isNotEmpty)
      'implements ${e.interfaces.map(_type).join(', ')}',
  ].join(' ');
  final members = <Element>[
    if (e is! EnumElement) ...e.constructors,
    ...e.fields.where(
      (f) =>
          !f.isOriginGetterSetter && !f.isEnumConstant && !f.isOriginEnumValues,
    ),
    ...e.getters.where((g) => g.isOriginDeclaration),
    ...e.setters.where((s) => s.isOriginDeclaration),
    ...e.methods.where((m) => m.isOriginDeclaration),
  ];
  return [
    '${_annotations(e)}$header',
    if (e is EnumElement)
      'values: ${e.constants.map((c) => c.displayName).join(', ')}',
    ...(members.where(_public).map(_member).toList()..sort()),
  ];
}

String _member(Element e) {
  final words = <String>[];
  if (e is ConstructorElement) {
    if (e.isConst) words.add('const');
    if (e.isFactory) words.add('factory');
    words.add('${e.displayName}${_parameters(e.formalParameters)}');
  } else if (e is PropertyInducingElement) {
    if (e is FieldElement && e.isStatic) words.add('static');
    if (e.isLate) words.add('late');
    if (e.isConst) {
      words.add('const');
    } else if (e.isFinal) {
      words.add('final');
    }
    words.add('${_type(e.type)} ${e.displayName}');
    if (e.isConst && e.constantInitializer != null) {
      words.add('= ${e.constantInitializer!.toSource()}');
    }
  } else if (e is ExecutableElement) {
    if (e is! TopLevelFunctionElement && e.isStatic) words.add('static');
    if (e.isAbstract) words.add('abstract');
    words.add(_type(e.returnType));
    if (e is GetterElement) words.add('get');
    if (e is SetterElement) words.add('set');
    if (e is MethodElement && e.isOperator) words.add('operator');
    words.add(
      '${e.displayName}${_bounds(e.typeParameters)}'
      '${e is GetterElement ? '' : _parameters(e.formalParameters)}',
    );
  } else {
    throw StateError('Unsupported public element: $e');
  }
  return '${_annotations(e)}${words.join(' ')}';
}
