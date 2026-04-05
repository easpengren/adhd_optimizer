import 'package:flutter/material.dart';

/// Values to create a timed block on the primary Google Calendar.
class CalendarEventDraft {
  const CalendarEventDraft({
    required this.title,
    required this.startLocal,
    required this.durationMinutes,
  });

  final String title;
  final DateTime startLocal;
  final int durationMinutes;
}

/// Returns a draft if the user confirms; `null` if cancelled.
Future<CalendarEventDraft?> showAddCalendarEventDialog(
  BuildContext context, {
  required DateTime initialStartLocal,
}) async {
  return showDialog<CalendarEventDraft>(
    context: context,
    builder: (BuildContext ctx) => _AddCalendarEventDialog(
      initialStartLocal: initialStartLocal,
    ),
  );
}

class _AddCalendarEventDialog extends StatefulWidget {
  const _AddCalendarEventDialog({required this.initialStartLocal});

  final DateTime initialStartLocal;

  @override
  State<_AddCalendarEventDialog> createState() =>
      _AddCalendarEventDialogState();
}

class _AddCalendarEventDialogState extends State<_AddCalendarEventDialog> {
  late final TextEditingController _titleCtrl;
  late TimeOfDay _time;
  int _durationMinutes = 30;

  static const List<int> _durationChoices = <int>[15, 30, 45, 60, 90, 120];

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController();
    _time = TimeOfDay.fromDateTime(widget.initialStartLocal);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final String t = _titleCtrl.text.trim();
    if (t.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a title.')),
      );
      return;
    }
    final DateTime day = DateTime(
      widget.initialStartLocal.year,
      widget.initialStartLocal.month,
      widget.initialStartLocal.day,
    );
    final DateTime startLocal = DateTime(
      day.year,
      day.month,
      day.day,
      _time.hour,
      _time.minute,
    );
    Navigator.of(context).pop(
      CalendarEventDraft(
        title: t,
        startLocal: startLocal,
        durationMinutes: _durationMinutes,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add calendar event'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Title',
                hintText: 'What is this block for?',
              ),
              textCapitalization: TextCapitalization.sentences,
              autofocus: true,
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Starts'),
              trailing: Text(
                _time.format(context),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              onTap: () async {
                final TimeOfDay? picked = await showTimePicker(
                  context: context,
                  initialTime: _time,
                );
                if (picked != null) {
                  setState(() => _time = picked);
                }
              },
            ),
            DropdownButtonFormField<int>(
              decoration: const InputDecoration(labelText: 'Duration'),
              value: _durationChoices.contains(_durationMinutes)
                  ? _durationMinutes
                  : 30,
              items: _durationChoices
                  .map(
                    (int m) => DropdownMenuItem<int>(
                      value: m,
                      child: Text('$m min'),
                    ),
                  )
                  .toList(),
              onChanged: (int? v) {
                if (v != null) {
                  setState(() => _durationMinutes = v);
                }
              },
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}
