import 'dart:convert';

import 'package:google_generative_ai/google_generative_ai.dart';

import '../adhd/habit_science.dart';
import '../config/gemini_config.dart';

/// Recurring calendar block for habits (music, cleaning, etc.).
class GeminiHabitBlock {
  GeminiHabitBlock({
    required this.title,
    required this.durationMinutes,
    required this.recurrence,
    required this.byDays,
    required this.startHourLocal,
    required this.startMinuteLocal,
    this.implementationCue,
  });

  final String title;
  final int durationMinutes;
  /// `daily`, `weekdays`, or `weekly`.
  final String recurrence;
  /// RRULE day codes: MO, TU, … (may be empty for generic weekly).
  final List<String> byDays;
  final int startHourLocal;
  final int startMinuteLocal;
  /// Optional if–when plan (shown in calendar description).
  final String? implementationCue;
}

/// One step from breaking a parent task into subtasks (Gemini output).
class GeminiBreakdownStep {
  GeminiBreakdownStep({
    required this.title,
    this.estimateMinutes,
    this.implementationCue,
  });

  final String title;
  final int? estimateMinutes;
  final String? implementationCue;
}

/// One task line parsed from natural language (Gemini output).
class GeminiParsedTask {
  GeminiParsedTask({
    required this.title,
    this.dueYyyyMmDd,
    this.estimateMinutes,
    this.subtasks = const <String>[],
    this.implementationCue,
  });

  final String title;
  final String? dueYyyyMmDd;
  final int? estimateMinutes;
  final List<String> subtasks;
  /// If–when implementation intention (stored in Google Task notes).
  final String? implementationCue;
}

/// Uses Gemini to turn free text into structured tasks and to build read-aloud scripts.
class GeminiTasksService {
  GeminiTasksService();

  GenerativeModel? _jsonModel() {
    if (!GeminiConfig.hasApiKey) {
      return null;
    }
    return GenerativeModel(
      model: 'gemini-2.0-flash',
      apiKey: GeminiConfig.apiKey,
      generationConfig: GenerationConfig(
        temperature: 0.2,
        responseMimeType: 'application/json',
      ),
    );
  }

  GenerativeModel? _textModel() {
    if (!GeminiConfig.hasApiKey) {
      return null;
    }
    return GenerativeModel(
      model: 'gemini-2.0-flash',
      apiKey: GeminiConfig.apiKey,
      generationConfig: GenerationConfig(temperature: 0.4),
    );
  }

  /// Parses user text into tasks (title, optional due YYYY-MM-DD, estimate minutes, subtasks).
  Future<List<GeminiParsedTask>> parseTasksFromText(String userText) async {
    final GenerativeModel? model = _jsonModel();
    if (model == null) {
      throw StateError('Set GEMINI_API_KEY (dart-define or build config).');
    }
    final String prompt =
        'The user describes things they need to do. Extract a JSON object with key '
        '"tasks" array. Each element: '
        '{"title": string (required), "due": string|null (YYYY-MM-DD or null), '
        '"estimate_minutes": number|null, "subtasks": string[], '
        '"implementation_cue": string|null }. '
        'Split vague items into concrete tasks. Today is contextually "soon" if they say today/tomorrow.\n'
        'Set "implementation_cue" to a short if–when plan when possible '
        '(e.g. "After dinner, I open the app" or "Right after my first coffee"). Use null if not inferable.\n'
        'IMPORTANT: For every task, set "estimate_minutes" to a positive integer for one focused work session '
        '(typical range 10–180). Guess realistic minutes from the title and context; use 5 only for trivial errands. '
        'If you truly cannot estimate, use null.\n'
        'For **skills** (music, language, coding, art), use **subtasks** for concrete practice steps '
        '(e.g. scales, one exercise, one module).\n'
        'User message:\n$userText';
    final GenerateContentResponse response =
        await model.generateContent(<Content>[Content.text(prompt)]);
    final String? raw = response.text;
    if (raw == null || raw.trim().isEmpty) {
      return <GeminiParsedTask>[];
    }
    final Object? decoded = json.decode(raw);
    if (decoded is! Map<String, dynamic>) {
      return <GeminiParsedTask>[];
    }
    final Object? arr = decoded['tasks'];
    if (arr is! List<dynamic>) {
      return <GeminiParsedTask>[];
    }
    final List<GeminiParsedTask> out = <GeminiParsedTask>[];
    for (final Object? item in arr) {
      if (item is! Map<String, dynamic>) {
        continue;
      }
      final String? title = item['title'] as String?;
      if (title == null || title.trim().isEmpty) {
        continue;
      }
      final String? due = item['due'] as String?;
      final int? est = (item['estimate_minutes'] as num?)?.toInt();
      final List<String> subs = <String>[];
      final Object? st = item['subtasks'];
      if (st is List<dynamic>) {
        for (final Object? s in st) {
          if (s is String && s.trim().isNotEmpty) {
            subs.add(s.trim());
          }
        }
      }
      final String? dueNorm =
          (due == null || due.trim().isEmpty) ? null : due.trim();
      final String? cue = item['implementation_cue'] as String?;
      final String? cueNorm =
          (cue == null || cue.trim().isEmpty) ? null : cue.trim();
      out.add(
        GeminiParsedTask(
          title: title.trim(),
          dueYyyyMmDd: dueNorm,
          estimateMinutes: est,
          subtasks: subs,
          implementationCue: cueNorm,
        ),
      );
    }
    return out;
  }

  /// Splits one task into ordered, actionable subtasks (for Google Tasks children).
  Future<List<GeminiBreakdownStep>> breakDownTask({
    required String title,
    String? dueSummary,
    String? userNotes,
    int? parentEstimateMinutes,
  }) async {
    final GenerativeModel? model = _jsonModel();
    if (model == null) {
      throw StateError('Set GEMINI_API_KEY (dart-define or build config).');
    }
    final StringBuffer ctx = StringBuffer('Parent task title: $title\n');
    if (dueSummary != null && dueSummary.isNotEmpty) {
      ctx.writeln('Due context: $dueSummary');
    }
    if (parentEstimateMinutes != null && parentEstimateMinutes > 0) {
      ctx.writeln('Parent rough estimate (minutes): $parentEstimateMinutes');
    }
    if (userNotes != null && userNotes.trim().isNotEmpty) {
      ctx.writeln('User notes (ignore adhd: metadata lines): ${userNotes.trim()}');
    }
    final String prompt =
        'The user needs **ordered subtasks** for ONE parent task so they can execute step-by-step '
        '(Small first step, no shame.)\n'
        'Return JSON: { "steps": [ '
        '{"title": string (required), "estimate_minutes": number|null, "implementation_cue": string|null } ] }.\n'
        'Rules:\n'
        '- 4–12 steps. First step must be the **smallest** concrete action (2–25 min if possible).\n'
        '- Titles are short imperative phrases (e.g. "Open the doc", "Email Alex for numbers").\n'
        '- Order is the suggested order of work.\n'
        '- "estimate_minutes" per step: 5–120 typical; sum roughly plausible vs the parent scope.\n'
        '- "implementation_cue": optional if–when for that step, or null.\n'
        '- Do not repeat the parent title as a single step; split real work.\n'
        '- No nested JSON; no sub-subtasks.\n\n'
        '${ctx.toString()}';
    final GenerateContentResponse response =
        await model.generateContent(<Content>[Content.text(prompt)]);
    final String? raw = response.text;
    if (raw == null || raw.trim().isEmpty) {
      return <GeminiBreakdownStep>[];
    }
    final Object? decoded = json.decode(raw);
    if (decoded is! Map<String, dynamic>) {
      return <GeminiBreakdownStep>[];
    }
    final Object? arr = decoded['steps'];
    if (arr is! List<dynamic>) {
      return <GeminiBreakdownStep>[];
    }
    final List<GeminiBreakdownStep> out = <GeminiBreakdownStep>[];
    for (final Object? item in arr) {
      if (item is! Map<String, dynamic>) {
        continue;
      }
      final String? stepTitle = item['title'] as String?;
      if (stepTitle == null || stepTitle.trim().isEmpty) {
        continue;
      }
      final int? est = (item['estimate_minutes'] as num?)?.toInt();
      final String? cue = item['implementation_cue'] as String?;
      final String? cueNorm =
          (cue == null || cue.trim().isEmpty) ? null : cue.trim();
      out.add(
        GeminiBreakdownStep(
          title: stepTitle.trim(),
          estimateMinutes: est,
          implementationCue: cueNorm,
        ),
      );
    }
    return out;
  }

  /// Parses habits the user wants to practice (music, cleaning, exercise) into calendar blocks.
  Future<List<GeminiHabitBlock>> parseHabitBlocksFromText(String userText) async {
    final GenerativeModel? model = _jsonModel();
    if (model == null) {
      throw StateError('Set GEMINI_API_KEY (dart-define or build config).');
    }
    final String prompt =
        'The user wants recurring time blocks on their calendar to build habits '
        '(examples: practice piano, write songs, clean kitchen, laundry, exercise). '
        'Return JSON: { "habits": [ { '
        '"title": string (short calendar title), '
        '"duration_minutes": number (20–120 typical), '
        '"recurrence": string, one of "daily", "weekdays", "weekly", '
        '"by_days": string[] (only for weekly: use two-letter uppercase days MO,TU,WE,TH,FR,SA,SU; '
        'e.g. weekend music = SA,SU; empty [] if daily or weekdays), '
        '"start_hour_local": number (0-23, preferred time of day), '
        '"start_minute_local": number (0 or 30 usually) '
        '} ] }. '
        'Infer reasonable schedules from natural language. At least one habit if they describe any.\n'
        '${geminiHabitResearchPromptSuffix()}'
        'User message:\n$userText';
    final GenerateContentResponse response =
        await model.generateContent(<Content>[Content.text(prompt)]);
    final String? raw = response.text;
    if (raw == null || raw.trim().isEmpty) {
      return <GeminiHabitBlock>[];
    }
    final Object? decoded = json.decode(raw);
    if (decoded is! Map<String, dynamic>) {
      return <GeminiHabitBlock>[];
    }
    final Object? arr = decoded['habits'];
    if (arr is! List<dynamic>) {
      return <GeminiHabitBlock>[];
    }
    final List<GeminiHabitBlock> out = <GeminiHabitBlock>[];
    for (final Object? item in arr) {
      if (item is! Map<String, dynamic>) {
        continue;
      }
      final String? title = item['title'] as String?;
      if (title == null || title.trim().isEmpty) {
        continue;
      }
      final int dur = (item['duration_minutes'] as num?)?.toInt() ?? 45;
      String rec = (item['recurrence'] as String?)?.toLowerCase().trim() ?? 'weekly';
      if (rec != 'daily' && rec != 'weekdays' && rec != 'weekly') {
        rec = 'weekly';
      }
      final List<String> byDays = <String>[];
      final Object? bd = item['by_days'];
      if (bd is List<dynamic>) {
        for (final Object? x in bd) {
          if (x is String && x.trim().isNotEmpty) {
            byDays.add(x.trim().toUpperCase());
          }
        }
      }
      final int sh = (item['start_hour_local'] as num?)?.toInt() ?? 9;
      final int sm = (item['start_minute_local'] as num?)?.toInt() ?? 0;
      out.add(
        GeminiHabitBlock(
          title: title.trim(),
          durationMinutes: dur.clamp(10, 180),
          recurrence: rec,
          byDays: byDays,
          startHourLocal: sh.clamp(0, 23),
          startMinuteLocal: sm.clamp(0, 59),
        ),
      );
    }
    return out;
  }

  /// Gentle motivation: stakes, a short visualization, and plausible feelings after completion.
  /// For ADHD-friendly reminders—no shame, no medical advice.
  Future<String> buildMotivationReflection({
    required String title,
    String? dueSummary,
    int? estimateMinutes,
    String? userNotes,
    String? implementationCue,
  }) async {
    final GenerativeModel? model = _textModel();
    if (model == null) {
      throw StateError('Set GEMINI_API_KEY (dart-define or build config).');
    }
    final StringBuffer ctx = StringBuffer('Task title: $title\n');
    if (dueSummary != null && dueSummary.isNotEmpty) {
      ctx.writeln('Due: $dueSummary');
    }
    if (estimateMinutes != null && estimateMinutes > 0) {
      ctx.writeln('Rough session size they estimated: ~$estimateMinutes min');
    }
    if (implementationCue != null && implementationCue.trim().isNotEmpty) {
      ctx.writeln('Their if–when cue: ${implementationCue.trim()}');
    }
    if (userNotes != null && userNotes.trim().isNotEmpty) {
      ctx.writeln('Their notes (no app metadata): ${userNotes.trim()}');
    }
    final String prompt =
        'You help someone who struggles with focus and follow-through connect to motivation for **one** task. '
        'Write in **second person** ("you"). Keep it warm, concrete, and compact—'
        'no shame, hustle culture, or toxic positivity. No medical or therapy advice.\n\n'
        'Use **exactly** these Markdown headings in order:\n\n'
        '## Why this matters\n'
        '2–4 sentences: real stakes—who benefits, what gets easier, or what gets unblocked. '
        'If context is thin, infer plausible stakes from the title.\n\n'
        '## Visualize\n'
        'One short guided visualization (4–7 sentences): invite them to picture a specific moment '
        'when this work is done—sensory details welcome—or a calm scene that stands for completion. '
        'Use gentle invitations ("you might imagine…"), not commands.\n\n'
        '## When it\'s done, you might feel…\n'
        '2–4 sentences: plausible emotional or body sensations (relief, lightness, pride, '
        'shoulders dropping)—frame as possibilities ("you might notice…"), not guarantees.\n\n'
        'Context:\n${ctx.toString()}';
    final GenerateContentResponse response =
        await model.generateContent(<Content>[Content.text(prompt)]);
    final String? raw = response.text?.trim();
    if (raw == null || raw.isEmpty) {
      return '## Why this matters\n'
          'Showing up for this moves something you care about forward.\n\n'
          '## Visualize\n'
          'Take one slow breath, then picture the smallest next step done—just that.\n\n'
          '## When it\'s done, you might feel…\n'
          'A little more room to breathe.';
    }
    return raw;
  }

  /// Short spoken briefing for TTS (2–4 sentences).
  Future<String> buildReadAloudScript(List<String> lines) async {
    final GenerativeModel? model = _textModel();
    if (model == null) {
      return lines.join('. ');
    }
    final String prompt =
        'Read these task titles aloud in a friendly, concise way (2–5 short sentences), '
        'second person, no bullet symbols. Tasks:\n${lines.join('\n')}';
    final GenerateContentResponse response =
        await model.generateContent(<Content>[Content.text(prompt)]);
    return response.text?.trim() ?? lines.join('. ');
  }
}
