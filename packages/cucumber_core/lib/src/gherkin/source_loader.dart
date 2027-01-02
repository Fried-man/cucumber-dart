import 'package:cucumber_gherkin/cucumber_gherkin.dart';
import 'package:cucumber_messages/cucumber_messages.dart' as messages;

import '../runtime/ids.dart';
import 'gherkin_index.dart';

/// The contents of a feature file, supplied by the host.
final class FeatureSource {
  /// Creates a source with [uri] (relative to the package root, with forward
  /// slashes) and its contents [data].
  const FeatureSource({required this.uri, required this.data});

  /// The URI reported in messages, such as `features/belly.feature`.
  final String uri;

  /// The Gherkin text.
  final String data;
}

/// A parsed feature file.
final class LoadedFeature {
  LoadedFeature._({
    required this.uri,
    required this.envelopes,
    required this.document,
    required this.index,
    required this.pickles,
    required this.parseErrors,
  });

  /// The feature file URI.
  final String uri;

  /// The messages for this file: `source`, then `gherkinDocument` or
  /// `parseError`s, then `pickle`s.
  final List<messages.Envelope> envelopes;

  /// The Gherkin document, unless parsing failed.
  final messages.GherkinDocument? document;

  /// An index of the document's AST nodes, unless parsing failed.
  final GherkinIndex? index;

  /// The pickles (executable scenarios), in document order. Their collections
  /// are read-only, including nested table rows and cells.
  final List<messages.Pickle> pickles;

  /// The parse errors, if parsing failed.
  final List<messages.ParseError> parseErrors;

  /// Whether parsing failed.
  bool get hasParseErrors => parseErrors.isNotEmpty;
}

/// Parses feature files with `package:cucumber_gherkin`.
final class SourceLoader {
  /// Creates a loader allocating AST and pickle IDs from [ids].
  const SourceLoader(this.ids);

  /// The ID scheme.
  final IdScheme ids;

  /// Parses [source].
  LoadedFeature load(FeatureSource source) {
    final envelopes = generateMessages(
      source.data,
      source.uri,
      GherkinOptions(idGenerator: ids.forSource(source.uri)),
    );
    messages.GherkinDocument? document;
    final pickles = <messages.Pickle>[];
    final parseErrors = <messages.ParseError>[];
    for (final (i, envelope) in envelopes.indexed) {
      if (envelope.gherkinDocument case final doc?) document = doc;
      if (envelope.pickle case final pickle?) {
        final frozen = _freezePickle(pickle);
        pickles.add(frozen);
        envelopes[i] = messages.Envelope(pickle: frozen);
      }
      if (envelope.parseError case final error?) parseErrors.add(error);
    }
    return LoadedFeature._(
      uri: source.uri,
      envelopes: List.unmodifiable(envelopes),
      document: document,
      index: document == null ? null : GherkinIndex(document),
      pickles: List.unmodifiable(pickles),
      parseErrors: List.unmodifiable(parseErrors),
    );
  }

  /// Parses every source, in order. Throws [ArgumentError] for a repeated URI
  /// within this call: a URI identifies one document and its static IDs.
  List<LoadedFeature> loadAll(Iterable<FeatureSource> sources) {
    final seen = <String>{};
    final features = <LoadedFeature>[];
    for (final source in sources) {
      if (!seen.add(source.uri)) {
        throw ArgumentError.value(
          source.uri,
          'sources',
          'Duplicate feature URI',
        );
      }
      features.add(load(source));
    }
    return features;
  }
}

// Messages has final fields but accepts mutable lists. The same pickle is
// exposed to hosts, used for execution and retained in the result.
messages.Pickle _freezePickle(messages.Pickle pickle) => messages.Pickle(
  id: pickle.id,
  uri: pickle.uri,
  location: pickle.location,
  name: pickle.name,
  language: pickle.language,
  tags: List.unmodifiable(pickle.tags),
  astNodeIds: List.unmodifiable(pickle.astNodeIds),
  steps: List.unmodifiable([
    for (final step in pickle.steps)
      messages.PickleStep(
        id: step.id,
        text: step.text,
        type: step.type,
        astNodeIds: List.unmodifiable(step.astNodeIds),
        argument: switch (step.argument) {
          messages.PickleStepArgument(dataTable: final table?) =>
            messages.PickleStepArgument(
              docString: step.argument!.docString,
              dataTable: messages.PickleTable(
                argumentIndex: table.argumentIndex,
                rows: List.unmodifiable([
                  for (final row in table.rows)
                    messages.PickleTableRow(
                      cells: List.unmodifiable(row.cells),
                    ),
                ]),
              ),
            ),
          final argument => argument,
        },
      ),
  ]),
);
