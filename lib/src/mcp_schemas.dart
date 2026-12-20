import 'dart:convert';

import 'timeline_models.dart';

const mcpToolPrefix = 'frameweave_';
const mcpLegacyToolPrefix = 'bootcamp_';

const mcpEditOptions = {
  'lesson',
  'dry_run',
  'save',
  'operation_id',
  'submit_for_review',
};

const _nonblank = {'type': 'string', 'minLength': 1, 'pattern': r'\S'};
const _positive = {'type': 'number', 'exclusiveMinimum': 0};
const _startTime = {'type': 'number', 'minimum': 0};
const _unit = {'type': 'number', 'minimum': 0, 'maximum': 1};
const _size = {'type': 'number', 'minimum': .01, 'maximum': 1};
const _overlaySize = {'type': 'number', 'minimum': .05, 'maximum': 1};

const _annotationFields = {
  'annotation_id': _nonblank,
  'start_seconds': _startTime,
  'end_seconds': _positive,
  'x': _unit,
  'y': _unit,
  'width': _size,
  'height': _size,
  'label': _nonblank,
  'note': {'type': 'string'},
  'ai_instruction': {'type': 'string'},
  'ai_status': _nonblank,
};

final List<Map<String, dynamic>> mcpToolDefinitions = _buildSchemas();

/// Validates [input] against the JSON Schema advertised by `tools/list` before
/// mutating or reading any lesson editing session.
void validateMcpFields(
  Map<Object?, Object?> input,
  Map<Object?, Object?> schema,
  String path,
) {
  final properties = schema['properties'] as Map<Object?, Object?>;
  for (final key in schema['required'] as List<Object?>? ?? const []) {
    if (!input.containsKey(key)) {
      throw ArgumentError('$path.$key is required');
    }
  }
  final alternatives = schema['anyOf'] as List<Object?>?;
  if (alternatives != null &&
      !alternatives.any(
        (rule) => ((rule as Map<Object?, Object?>)['required'] as List<Object?>)
            .every(input.containsKey),
      )) {
    throw ArgumentError('$path needs at least one required field');
  }
  final exclusive = schema['oneOf'] as List<Object?>?;
  if (exclusive != null) {
    final matched = exclusive
        .where(
          (rule) =>
              ((rule as Map<Object?, Object?>)['required'] as List<Object?>)
                  .every(input.containsKey),
        )
        .length;
    if (matched != 1) {
      throw ArgumentError('$path must satisfy exactly one exclusive option');
    }
  }
  final forbidden = schema['not'] as Map<Object?, Object?>?;
  if (forbidden != null) {
    final required = forbidden['required'] as List<Object?>?;
    if (required != null && required.every(input.containsKey)) {
      throw ArgumentError('$path contains mutually incompatible fields');
    }
  }

  for (final entry in input.entries) {
    final key = '$path.${entry.key}';
    final field = properties[entry.key] as Map<Object?, Object?>?;
    if (field == null) throw ArgumentError('Unknown field $key');
    _validateValue(entry.value, field, key);
  }
}

void _validateValue(Object? value, Map<Object?, Object?> field, String key) {
  final type = field['type'];
  bool accepts(String name) =>
      type == name || (type is List && type.contains(name));
  final minItems = (field['minItems'] as num?)?.toInt() ?? 0;
  final pattern = field['pattern'] as String?;
  final maxLength = (field['maxLength'] as num?)?.toInt();
  final minLength = (field['minLength'] as num?)?.toInt();
  final enumValues = field['enum'] as List<Object?>?;
  final minimum = field['minimum'] as num?;
  final exclusiveMinimum = field['exclusiveMinimum'] as num?;
  final maximum = field['maximum'] as num?;

  final valid = switch (value) {
    bool() => accepts('boolean'),
    String() =>
      accepts('string') &&
          (minLength == null || value.runes.length >= minLength) &&
          (pattern == null || RegExp(pattern).hasMatch(value)) &&
          (maxLength == null || value.runes.length <= maxLength) &&
          (enumValues == null || enumValues.contains(value)),
    num() =>
      value.isFinite &&
          (accepts('number') ||
              (accepts('integer') && value.toInt() == value)) &&
          (minimum == null || value >= minimum) &&
          (exclusiveMinimum == null || value > exclusiveMinimum) &&
          (maximum == null || value <= maximum),
    List<Object?>() => accepts('array') && value.length >= minItems,
    _ => false,
  };
  if (!valid) throw ArgumentError('Invalid $key (expected $type)');

  if (value is List<Object?>) {
    final items = field['items'] as Map<Object?, Object?>?;
    if (items == null) return;
    final variants = items['oneOf'] as List<Object?>?;
    if (variants != null) {
      for (final (index, operation) in value.indexed) {
        if (operation is! Map<Object?, Object?>) {
          throw ArgumentError('$key[$index] must be an object');
        }
        final variant = variants.cast<Map<Object?, Object?>>().firstWhere((
          item,
        ) {
          final props = item['properties'] as Map<Object?, Object?>;
          final typeProp = props['type'] as Map<Object?, Object?>;
          return typeProp['const'] == operation['type'];
        }, orElse: () => throw ArgumentError('Invalid $key[$index].type'));
        validateMcpFields(operation, variant, '$key[$index]');
      }
    } else {
      for (final (index, element) in value.indexed) {
        _validateValue(element, items, '$key[$index]');
      }
    }
  }
}

List<Map<String, dynamic>> _buildSchemas() {
  final decoded = jsonDecode(jsonEncode(_templates)) as List<Object?>;
  final tools = decoded
      .map((item) => Map<String, dynamic>.from(item! as Map))
      .toList();
  final variants = <Map<String, dynamic>>[];
  for (final tool in tools) {
    final schema = tool['inputSchema'] as Map<String, dynamic>;
    final properties = schema['properties'] as Map<String, dynamic>;
    schema['additionalProperties'] = false;
    if (properties.containsKey('lesson')) {
      properties['lesson'] = {
        ..._nonblank,
        'type': ['string', 'integer'],
        'description': 'Lesson number, slug, title or stem',
      };
    }
    if (!properties.containsKey('save')) continue;
    final type = (tool['name'] as String).substring(mcpToolPrefix.length);
    final batch = type == 'apply_edit_plan';
    if (batch) {
      (properties['operations'] as Map<String, dynamic>)['items'] = {
        'oneOf': variants,
      };
    } else {
      if (type == 'trim_clip' || type == 'update_annotation') {
        final fields = type == 'trim_clip'
            ? ['start_seconds', 'end_seconds', 'left_by', 'right_by']
            : _annotationFields.keys.where((key) => key != 'annotation_id');
        schema['anyOf'] = [
          for (final key in fields)
            {
              'required': [key],
            },
        ];
      } else if (type == 'set_mix_volume') {
        schema['oneOf'] = [
          {
            'required': ['track_id'],
          },
          {
            'required': ['clip_id'],
          },
        ];
        schema['anyOf'] = [
          {
            'required': ['volume'],
          },
          {
            'required': ['muted'],
          },
        ];
      }
      final requiredList =
          schema['required'] as List<Object?>? ?? const <Object?>[];
      // Strip the entire transaction envelope before adding its flags below.
      variants.add({
        ...schema,
        'required': ['type', ...requiredList.where((k) => k != 'lesson')],
        'properties': {
          'type': {'type': 'string', 'const': type},
          for (final entry in properties.entries)
            if (!mcpEditOptions.contains(entry.key)) entry.key: entry.value,
        },
      });
    }
    properties['operation_id'] = {..._nonblank, 'maxLength': 200};
    properties['dry_run'] = {'type': 'boolean', 'default': batch};
    properties['submit_for_review'] = {
      'type': 'boolean',
      'default': false,
      'description': 'Explicitly hand a dry run to the desktop for review.',
    };
    // JSON Schema defaults are annotations. A missing dry_run means preview
    // for a batch, but staging for a single operation.
    schema['if'] = {
      if (!batch) 'required': ['dry_run'],
      'properties': {
        'dry_run': {'const': true},
      },
    };
    schema['then'] = {
      'properties': {
        'save': {'const': false},
      },
    };
    schema['else'] = {
      'properties': {
        'submit_for_review': {'const': false},
      },
    };
  }
  return tools;
}

const List<Map<String, dynamic>> _templates = [
  {
    'name': 'frameweave_list_edit_plans',
    'description':
        'List proposals handed to the desktop reviewer for this lesson.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'properties': {'lesson': <String, dynamic>{}},
    },
  },
  {
    'name': 'frameweave_list_lessons',
    'description':
        'List course lessons and their timeline summaries. Start here when '
        'the user refers to a lesson by title or number.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'query': {'type': 'string'},
        'limit': {'type': 'integer', 'minimum': 1},
      },
    },
  },
  {
    'name': 'frameweave_get_course_timeline',
    'description':
        'Read the course timeline, assets, annotations and AI requests '
        'before proposing an edit.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'properties': {
        'lesson': <String, dynamic>{},
        'include_assets': {'type': 'boolean'},
      },
    },
  },
  {
    'name': 'frameweave_find_assets',
    'description':
        'Find usable course assets by kind or natural-language query.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'properties': {
        'lesson': <String, dynamic>{},
        'kind': {
          'type': 'string',
          'enum': ['video', 'image', 'audio', 'text', 'subtitle'],
        },
        'query': {'type': 'string'},
        'existing_only': {'type': 'boolean'},
      },
    },
  },
  {
    'name': 'frameweave_search_transcript',
    'description':
        'Search lesson subtitles and return matching time-coded transcript '
        'cues with nearby context. Exact phrase matching falls back to '
        'multi-word and Chinese token overlap.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'query'],
      'properties': {
        'lesson': <String, dynamic>{},
        'query': _nonblank,
        'limit': {'type': 'integer', 'minimum': 1, 'default': 20},
        'case_sensitive': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_locate_course_content',
    'description':
        'Locate likely course moments from a natural-language request using '
        'subtitle context and scene metadata. Results are heuristic and '
        'should be previewed.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'query'],
      'properties': {
        'lesson': <String, dynamic>{},
        'query': _nonblank,
        'limit': {'type': 'integer', 'minimum': 1, 'default': 10},
      },
    },
  },
  {
    'name': 'frameweave_apply_edit_plan',
    'description':
        'Apply a semantic multi-step course edit. Use dry_run=true first '
        'to preview the resulting timeline, then use dry_run=false and '
        'save=true to commit it.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'oneOf': [
        {
          'required': ['operations'],
        },
        {
          'required': ['plan_id'],
        },
      ],
      'not': {
        'required': ['plan_id', 'operation_id'],
      },
      'properties': {
        'lesson': <String, dynamic>{},
        'operations': {'type': 'array', 'minItems': 1},
        'plan_id': _nonblank,
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_trim_clip',
    'description':
        'Trim or reposition one clip while preserving source in/out bounds.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'clip_id'],
      'properties': {
        'lesson': <String, dynamic>{},
        'clip_id': _nonblank,
        'start_seconds': _startTime,
        'end_seconds': _positive,
        'left_by': {'type': 'number'},
        'right_by': {'type': 'number'},
        'minimum_duration': _positive,
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_add_image_overlay',
    'description':
        'Add an image asset as a positioned overlay on an image track.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'asset_id', 'start_seconds', 'duration_seconds'],
      'properties': {
        'lesson': <String, dynamic>{},
        'asset_id': _nonblank,
        'clip_id': _nonblank,
        'track_id': _nonblank,
        'find_free_track': {'type': 'boolean', 'default': false},
        'start_seconds': _startTime,
        'duration_seconds': {
          'type': 'number',
          'minimum': FrameWeaveTimelineClip.minimumDuration,
        },
        'x': _unit,
        'y': _unit,
        'width': _overlaySize,
        'height': _overlaySize,
        'opacity': _unit,
        'z_index': {'type': 'integer'},
        'label': _nonblank,
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_add_text_clip',
    'description':
        'Add a text card or subtitle clip to a text/subtitle layer with '
        'optional automatic non-overlapping track allocation.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'text', 'start_seconds', 'duration_seconds'],
      'properties': {
        'lesson': <String, dynamic>{},
        'kind': {
          'type': 'string',
          'enum': ['text', 'subtitle'],
          'default': 'text',
        },
        'text': _nonblank,
        'label': _nonblank,
        'clip_id': _nonblank,
        'track_id': _nonblank,
        'find_free_track': {'type': 'boolean', 'default': true},
        'start_seconds': _startTime,
        'duration_seconds': {
          'type': 'number',
          'minimum': FrameWeaveTimelineClip.minimumDuration,
        },
        'x': _unit,
        'y': _unit,
        'width': _overlaySize,
        'height': _overlaySize,
        'opacity': _unit,
        'z_index': {'type': 'integer'},
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_set_mix_volume',
    'description':
        'Adjust linear volume (0..1) and/or mute state on a sound-capable '
        'track or clip.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'properties': {
        'lesson': <String, dynamic>{},
        'track_id': _nonblank,
        'clip_id': _nonblank,
        'volume': _unit,
        'muted': {'type': 'boolean'},
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_move_clips_to_track',
    'description':
        'Move one or more unlocked clips onto another track of the same kind.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'clip_ids', 'target_track_id'],
      'properties': {
        'lesson': <String, dynamic>{},
        'clip_ids': {'type': 'array', 'minItems': 1, 'items': _nonblank},
        'target_track_id': _nonblank,
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_create_annotation',
    'description':
        'Create a time-bounded normalized region for review or AI guidance.',
    'inputSchema': {
      'type': 'object',
      'required': [
        'lesson',
        'start_seconds',
        'end_seconds',
        'x',
        'y',
        'width',
        'height',
      ],
      'properties': {
        'lesson': <String, dynamic>{},
        ..._annotationFields,
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_update_annotation',
    'description':
        'Edit annotation text, time range, normalized region or AI status.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'annotation_id'],
      'properties': {
        'lesson': <String, dynamic>{},
        ..._annotationFields,
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_delete_annotation',
    'description':
        'Delete an annotation. Linked AI requests are retained unless '
        'cascade=true.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'annotation_id'],
      'properties': {
        'lesson': <String, dynamic>{},
        'annotation_id': _nonblank,
        'cascade': {'type': 'boolean', 'default': false},
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_create_ai_request',
    'description':
        'Turn an annotation into a durable AI optimization request in the '
        'course outbox.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson', 'annotation_id', 'instruction'],
      'properties': {
        'lesson': <String, dynamic>{},
        'annotation_id': _nonblank,
        'instruction': _nonblank,
        'status': _nonblank,
        'annotation_status': _nonblank,
        'request_id': _nonblank,
        'save': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_save_timeline',
    'description': 'Persist the current AI edit session to course metadata.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'properties': {'lesson': <String, dynamic>{}},
    },
  },
  {
    'name': 'frameweave_reload_timeline',
    'description':
        'Reload the persisted course timeline so the AI session and desktop '
        'editor share the same saved state.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'properties': {
        'lesson': <String, dynamic>{},
        'discard_changes': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'frameweave_start_preview_render',
    'description':
        'Start an asynchronous local ffmpeg preview render for a lesson or '
        'time range. Poll the returned task id.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'properties': {
        'lesson': <String, dynamic>{},
        'start_seconds': _startTime,
        'end_seconds': _positive,
        'plan_id': _nonblank,
        'include_annotations': {'type': 'boolean'},
        'burn_subtitles': {'type': 'boolean'},
        'output_path': {
          ..._nonblank,
          'description':
              'New MP4 file within video-studio/previews, never overwrites '
              'existing files',
        },
      },
    },
  },
  {
    'name': 'frameweave_get_render_task',
    'description': 'Read the status of a preview render task.',
    'inputSchema': {
      'type': 'object',
      'required': ['task_id'],
      'properties': {
        'task_id': {
          'type': 'string',
          'minLength': 1,
          'pattern': r'^[a-zA-Z0-9_-]+$',
        },
      },
    },
  },
  {
    'name': 'frameweave_list_render_tasks',
    'description': 'List preview render tasks, optionally for one lesson.',
    'inputSchema': {
      'type': 'object',
      'properties': {'lesson': <String, dynamic>{}},
    },
  },
  {
    'name': 'frameweave_cancel_render_task',
    'description': 'Cancel a running preview render task.',
    'inputSchema': {
      'type': 'object',
      'required': ['task_id'],
      'properties': {
        'task_id': {
          'type': 'string',
          'minLength': 1,
          'pattern': r'^[a-zA-Z0-9_-]+$',
        },
      },
    },
  },
  {
    'name': 'frameweave_get_change_summary',
    'description':
        'Summarize timeline changes against the MCP session baseline for '
        'human review and approval.',
    'inputSchema': {
      'type': 'object',
      'required': ['lesson'],
      'properties': {
        'lesson': <String, dynamic>{},
        'set_baseline': {
          'type': 'boolean',
          'description': 'Set the current timeline as the comparison baseline',
        },
      },
    },
  },
];
