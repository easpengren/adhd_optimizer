/// Evidence-informed habit & skill-building ideas used in copy and Gemini prompts.
///
/// Themes (high level, not medical advice):
/// - **Spaced / distributed practice** — spreading sessions over days/weeks supports retention
///   more than single long cram sessions (spacing effects in cognitive science).
/// - **Implementation intentions** — specific if–when–where plans improve follow-through
///   (Gollwitzer; widely replicated).
/// - **Consistency over intensity** — frequent small sessions often beat rare marathons for
///   habits (behavior-change literature; “tiny habits” / friction reduction).
/// - **Deliberate practice** — short focused reps with clear sub-goals beat passive time-on-task
///   for skill (Ericsson tradition; quality of practice matters).
/// - **Context cues** — same time/place reduces decision fatigue (habit loop models).
/// - **Flexibility** — missing days is normal; restarting gently beats all-or-nothing thinking,
///   especially when attention and follow-through are hard.

/// Extra instructions appended to Gemini habit parsing (keeps blocks realistic).
String geminiHabitResearchPromptSuffix() {
  return '''
Apply habit-science heuristics when choosing durations and schedules:
- Prefer **shorter calendar blocks (about 15–45 minutes)** for new skills unless the user
  clearly asks for longer; skills improve with **focused reps**, not marathon sessions.
- Prefer **a sustainable weekly rhythm** (e.g. 3–5 sessions/week) before suggesting **daily**
  blocks, unless the user explicitly wants daily.
- Anchor **start_hour_local** to a **consistent time of day** the user implied (morning,
  after work, etc.) — stable cues support habits.
- For **weekly** habits, use **by_days** that match the user’s intent (e.g. weekends for
  creative work, weekdays for admin).
- **Cleaning/home care**: shorter recurring blocks beat rare “whole apartment” sessions.
''';
}

/// Short items for an in-app “research” section (title + one sentence).
List<({String title, String detail})> habitScienceSummaryItems() {
  return <({String title, String detail})>[
    (
      title: 'Spacing beats cramming',
      detail:
          'Spreading practice over days and weeks usually helps memory and skills more than one long session.',
    ),
    (
      title: 'Specific time & place',
      detail:
          'Planning when and where you’ll do something (“right after coffee at the keyboard”) makes follow-through easier.',
    ),
    (
      title: 'Small and repeatable',
      detail:
          'Short blocks you can keep are often better than ambitious sessions you skip.',
    ),
    (
      title: 'Focused reps for skills',
      detail:
          'For music, language, or craft, brief deliberate practice beats passive hours.',
    ),
    (
      title: 'Restart without shame',
      detail:
          'Missing a day is data, not failure — the next block still counts.',
    ),
  ];
}
