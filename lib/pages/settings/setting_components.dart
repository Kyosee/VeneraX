part of 'settings_page.dart';

class _SwitchSetting extends StatefulWidget {
  const _SwitchSetting({
    required this.title,
    required this.settingKey,
    this.onChanged,
    this.onToggleBeforeSave,
    this.subtitle,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
    this.enabled = true,
  });

  final String title;

  final String settingKey;

  final VoidCallback? onChanged;

  /// Runs only for a user toggle, so related changes share the same save.
  final ValueChanged<bool>? onToggleBeforeSave;

  final String? subtitle;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  final bool enabled;

  @override
  State<_SwitchSetting> createState() => _SwitchSettingState();
}

class _SwitchSettingState extends State<_SwitchSetting> {
  @override
  Widget build(BuildContext context) {
    var value = widget.comicId != null
        ? appdata.settings.getReaderSetting(
            widget.comicId!,
            widget.comicSource!,
            widget.settingKey,
          )
        : widget.useDeviceSettings
        ? appdata.settings.getDeviceReaderSetting(widget.settingKey)
        : appdata.settings[widget.settingKey];

    assert(value is bool);
    // The assert only fires in debug; a release build would pass null straight
    // into Switch and crash on the implicit cast. Same cause as the slider above.
    if (value is! bool) {
      Log.error(
        "Settings",
        "Switch setting '${widget.settingKey}' resolved to "
            "${value == null ? 'null' : value.runtimeType}; using false",
      );
      value = false;
    }

    return ListTile(
      title: _SettingLabel(
        title: widget.title,
        keys: [widget.settingKey],
        comicId: widget.comicId,
        sourceKey: widget.comicSource,
        useDeviceSettings: widget.useDeviceSettings,
        onReset: () {
          if (mounted) setState(() {});
          widget.onChanged?.call();
        },
      ),
      subtitle: widget.subtitle == null ? null : Text(widget.subtitle!),
      trailing: Switch(
        value: value,
        onChanged: widget.enabled
            ? (value) {
                setState(() {
                  if (widget.comicId != null) {
                    appdata.settings.setReaderSetting(
                      widget.comicId!,
                      widget.comicSource!,
                      widget.settingKey,
                      value,
                    );
                  } else if (widget.useDeviceSettings) {
                    appdata.settings.setDeviceReaderSetting(
                      widget.settingKey,
                      value,
                    );
                  } else {
                    appdata.settings[widget.settingKey] = value;
                  }
                });
                widget.onToggleBeforeSave?.call(value);
                appdata.saveData().then((_) {
                  widget.onChanged?.call();
                });
              }
            : null,
      ),
    );
  }
}

class _PageTurnModeSetting extends StatefulWidget {
  const _PageTurnModeSetting({
    this.onChanged,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
  });

  final void Function(String key)? onChanged;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  @override
  State<_PageTurnModeSetting> createState() => _PageTurnModeSettingState();
}

class _PageTurnModeSettingState extends State<_PageTurnModeSetting> {
  dynamic _read(String key) {
    if (widget.comicId != null) {
      return appdata.settings.getReaderSetting(
        widget.comicId!,
        widget.comicSource!,
        key,
      );
    } else if (widget.useDeviceSettings) {
      return appdata.settings.getDeviceReaderSetting(key);
    } else {
      return appdata.settings[key];
    }
  }

  void _write(String key, dynamic value) {
    if (widget.comicId != null) {
      appdata.settings.setReaderSetting(
        widget.comicId!,
        widget.comicSource!,
        key,
        value,
      );
    } else if (widget.useDeviceSettings) {
      appdata.settings.setDeviceReaderSetting(key, value);
    } else {
      appdata.settings[key] = value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _read('enableTapToTurnPages') == true;
    final reverse = _read('reverseTapToTurnPages') == true;
    final current = !enabled
        ? 'off'
        : reverse
        ? 'reverse'
        : 'normal';
    final options = {
      'off': "Off".tl,
      'normal': "Tap to turn Pages".tl,
      'reverse': "Reverse tap to turn Pages".tl,
    };

    void apply(String mode) {
      switch (mode) {
        case 'off':
          _write('enableTapToTurnPages', false);
        case 'normal':
          _write('enableTapToTurnPages', true);
          _write('reverseTapToTurnPages', false);
        case 'reverse':
          _write('enableTapToTurnPages', true);
          _write('reverseTapToTurnPages', true);
      }
      setState(() {});
      appdata.saveData().then((_) {
        widget.onChanged?.call('enableTapToTurnPages');
        widget.onChanged?.call('reverseTapToTurnPages');
      });
    }

    return ListTile(
      title: _SettingLabel(
        title: "Page turn mode".tl,
        keys: const ['enableTapToTurnPages', 'reverseTapToTurnPages'],
        comicId: widget.comicId,
        sourceKey: widget.comicSource,
        useDeviceSettings: widget.useDeviceSettings,
        onReset: () {
          if (mounted) setState(() {});
          widget.onChanged?.call('enableTapToTurnPages');
          widget.onChanged?.call('reverseTapToTurnPages');
        },
      ),
      // The long reversed-mode label must not consume the entire trailing
      // width of a narrow reader sidebar or device/comic scope row.
      subtitle: Text(options[current]!),
      trailing: PopupMenuButton<String>(
        tooltip: 'Page turn mode'.tl,
        initialValue: current,
        icon: const Icon(Icons.arrow_drop_down),
        itemBuilder: (_) => [
          for (final option in options.entries)
            PopupMenuItem(value: option.key, child: Text(option.value)),
        ],
        onSelected: apply,
      ),
    );
  }
}

class _TapGridSetting extends StatelessWidget {
  const _TapGridSetting({
    required this.profile,
    required this.defaultProfile,
    required this.initialProfile,
    required this.legacyActive,
    required this.onChanged,
    required this.onReset,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
  });

  final TapGridProfile? profile;
  final TapGridProfile defaultProfile;
  final TapGridProfile initialProfile;
  final bool legacyActive;
  final ValueChanged<TapGridProfile> onChanged;
  final VoidCallback onReset;
  final String? comicId;
  final String? comicSource;
  final bool useDeviceSettings;

  String _label(TapGridAction action) => switch (action) {
    TapGridAction.prev => 'Previous page'.tl,
    TapGridAction.next => 'Next page'.tl,
    TapGridAction.toolbar => 'Toggle toolbar'.tl,
    TapGridAction.none => 'No action'.tl,
  };

  IconData _icon(TapGridAction action) => switch (action) {
    TapGridAction.prev => Icons.skip_previous_outlined,
    TapGridAction.next => Icons.skip_next_outlined,
    TapGridAction.toolbar => Icons.menu,
    TapGridAction.none => Icons.block_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final enabled = profile?.enabled == true;
    final current = profile ?? initialProfile;
    final colors = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: _SettingLabel(
            title: 'Custom tap grid'.tl,
            keys: const [TapGridProfile.settingKey],
            comicId: comicId,
            sourceKey: comicSource,
            useDeviceSettings: useDeviceSettings,
            onReset: onReset,
          ),
          trailing: Switch(
            key: const ValueKey('tap-grid-enabled'),
            value: enabled,
            onChanged: (value) => onChanged(current.withEnabled(value)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                (enabled
                        ? 'Tap a region to edit. Overrides Page turn mode, including Off.'
                        : legacyActive
                        ? 'Your previous edge settings are still active. Enabling the grid changes the region boundaries; turning it off restores them.'
                        : 'Grid preview is not active. Turn it on or edit a region to use this layout.')
                    .tl,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _preview(context, current),
              const SizedBox(height: 8),
              Center(
                child: Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(
                      Icons.remove_rounded,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    Text(
                      'No action'.tl,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Keep at least one toolbar cell.'.tl,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 0,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.tonal(
                    onPressed: () => onChanged(TapGridProfile.antiAccidental()),
                    child: Text('Anti-accidental tap preset'.tl),
                  ),
                  TextButton(
                    onPressed: () => onChanged(defaultProfile),
                    child: Text('Restore default grid'.tl),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _preview(BuildContext context, TapGridProfile current) {
    final colors = context.colorScheme;
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.clamp(
          0.0,
          landscape ? 336.0 : 244.0,
        );
        // Keep equal physical thirds, including when labels use a large text scale.
        final labelHeight = MediaQuery.textScalerOf(context).scale(12) * 2.6;
        final minHeight = 3 * (labelHeight + 34);
        final height = (width * (landscape ? 0.8 : 1.5)).clamp(
          minHeight,
          double.infinity,
        );
        final radius = BorderRadius.circular(12);
        final lineColor = colors.onSurface.withValues(alpha: 0.29);
        return Center(
          child: SizedBox(
            key: const ValueKey('tap-grid-preview'),
            width: width,
            height: height,
            child: ClipRRect(
              borderRadius: radius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(child: _TapGridComicBackdrop(colors: colors)),
                  Material(
                    type: MaterialType.transparency,
                    child: Column(
                      children: [
                        for (var row = 0; row < 3; row++)
                          Expanded(
                            child: Row(
                              children: [
                                for (var col = 0; col < 3; col++)
                                  Expanded(
                                    child: _cell(
                                      context,
                                      current,
                                      row * 3 + col,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  IgnorePointer(
                    child: Stack(
                      children: [
                        for (var i = 1; i <= 2; i++) ...[
                          Positioned(
                            left: width * i / 3,
                            top: 0,
                            bottom: 0,
                            child: ColoredBox(
                              color: lineColor,
                              child: const SizedBox(width: 1),
                            ),
                          ),
                          Positioned(
                            top: height * i / 3,
                            left: 0,
                            right: 0,
                            child: ColoredBox(
                              color: lineColor,
                              child: const SizedBox(height: 1),
                            ),
                          ),
                        ],
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: radius,
                              border: Border.all(color: colors.outline),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _cell(BuildContext context, TapGridProfile current, int index) {
    final action = current.actions[index];
    final colors = context.colorScheme;
    final isToolbar = action == TapGridAction.toolbar;
    final isNone = action == TapGridAction.none;
    final foreground = isToolbar ? colors.onPrimaryContainer : colors.onSurface;
    return PopupMenuButton<TapGridAction>(
      key: ValueKey('tap-grid-cell-$index'),
      tooltip: '${index + 1}: ${_label(action)}',
      initialValue: action,
      itemBuilder: (_) => [
        for (final choice in TapGridAction.values)
          PopupMenuItem(
            value: choice,
            enabled: current.withAction(index, choice) != null,
            child: Text(_label(choice)),
          ),
      ],
      onSelected: (choice) {
        final next = current.withAction(index, choice);
        if (next != null) onChanged(next.withEnabled(true));
      },
      child: Ink(
        color: isToolbar
            ? colors.primary.withValues(alpha: 0.10)
            : Colors.transparent,
        child: SizedBox.expand(
          child: Center(
            child: ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: isNone
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(alpha: 0.77),
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            Icons.remove_rounded,
                            size: 17,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          color: isToolbar
                              ? colors.primaryContainer.withValues(alpha: 0.94)
                              : colors.surface.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 5,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(_icon(action), size: 20, color: foreground),
                              const SizedBox(height: 2),
                              Text(
                                isToolbar ? 'Toolbar'.tl : _label(action),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: foreground,
                                      fontWeight: isToolbar
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SelectSetting extends StatelessWidget {
  const SelectSetting({
    super.key,
    required this.title,
    required this.settingKey,
    required this.optionTranslation,
    this.onChanged,
    this.help,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
  });

  final String title;

  final String settingKey;

  final Map<String, String> optionTranslation;

  final VoidCallback? onChanged;

  final String? help;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (App.isMobile || constraints.maxWidth < 450) {
            return _DoubleLineSelectSettings(
              title: title,
              settingKey: settingKey,
              optionTranslation: optionTranslation,
              onChanged: onChanged,
              help: help,
              comicId: comicId,
              comicSource: comicSource,
              useDeviceSettings: useDeviceSettings,
            );
          } else {
            return _EndSelectorSelectSetting(
              title: title,
              settingKey: settingKey,
              optionTranslation: optionTranslation,
              onChanged: onChanged,
              help: help,
              comicId: comicId,
              comicSource: comicSource,
              useDeviceSettings: useDeviceSettings,
            );
          }
        },
      ),
    );
  }
}

class _DoubleLineSelectSettings extends StatefulWidget {
  const _DoubleLineSelectSettings({
    required this.title,
    required this.settingKey,
    required this.optionTranslation,
    this.onChanged,
    this.help,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
  });

  final String title;

  final String settingKey;

  final Map<String, String> optionTranslation;

  final VoidCallback? onChanged;

  final String? help;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  @override
  State<_DoubleLineSelectSettings> createState() =>
      _DoubleLineSelectSettingsState();
}

class _DoubleLineSelectSettingsState extends State<_DoubleLineSelectSettings> {
  @override
  Widget build(BuildContext context) {
    var value = widget.comicId != null
        ? appdata.settings.getReaderSetting(
            widget.comicId!,
            widget.comicSource!,
            widget.settingKey,
          )
        : widget.useDeviceSettings
        ? appdata.settings.getDeviceReaderSetting(widget.settingKey)
        : appdata.settings[widget.settingKey];

    return ListTile(
      title: _SettingLabel(
        title: widget.title,
        keys: [widget.settingKey],
        comicId: widget.comicId,
        sourceKey: widget.comicSource,
        useDeviceSettings: widget.useDeviceSettings,
        onReset: () {
          if (mounted) setState(() {});
          widget.onChanged?.call();
        },
      ),
      subtitle: Text(widget.optionTranslation[value] ?? "None".tl),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.help != null)
            IconButton(
              tooltip: "Help".tl,
              iconSize: 18,
              color: context.colorScheme.primary,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              visualDensity: VisualDensity.standard,
              icon: const Icon(Icons.help_outline),
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (context) {
                    return ContentDialog(
                      title: "Help".tl,
                      content: Text(
                        widget.help!,
                      ).paddingHorizontal(16).fixWidth(double.infinity),
                      actions: [
                        Button.filled(
                          onPressed: context.pop,
                          child: Text("OK".tl),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          const Icon(Icons.arrow_drop_down),
        ],
      ),
      onTap: () {
        var renderBox = context.findRenderObject() as RenderBox;
        var offset = renderBox.localToGlobal(Offset.zero);
        var size = renderBox.size;
        var rect = offset & size;
        final selection = App.isMobile
            ? showModalBottomSheet<String>(
                context: context,
                useSafeArea: true,
                showDragHandle: true,
                isScrollControlled: true,
                builder: (sheetContext) => SafeArea(
                  top: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                            child: Text(
                              widget.title,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          for (final entry in widget.optionTranslation.entries)
                            ListTile(
                              title: Text(entry.value),
                              selected: entry.key == value,
                              trailing: entry.key == value
                                  ? const Icon(Icons.check)
                                  : null,
                              onTap: () =>
                                  Navigator.pop(sheetContext, entry.key),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : showMenu<String>(
                elevation: 3,
                color: context.brightness == Brightness.light
                    ? const Color(0xFFF6F6F6)
                    : const Color(0xFF1E1E1E),
                context: context,
                position: RelativeRect.fromRect(
                  rect,
                  Offset.zero & MediaQuery.of(context).size,
                ),
                items: widget.optionTranslation.keys
                    .map(
                      (key) => PopupMenuItem(
                        value: key,
                        height: App.isMobile ? 46 : 40,
                        child: Text(widget.optionTranslation[key]!),
                      ),
                    )
                    .toList(),
              );
        selection.then((value) {
          if (value != null && mounted) {
            setState(() {
              if (widget.comicId != null) {
                appdata.settings.setReaderSetting(
                  widget.comicId!,
                  widget.comicSource!,
                  widget.settingKey,
                  value,
                );
              } else if (widget.useDeviceSettings) {
                appdata.settings.setDeviceReaderSetting(
                  widget.settingKey,
                  value,
                );
              } else {
                appdata.settings[widget.settingKey] = value;
              }
            });
            appdata.saveData();
            widget.onChanged?.call();
          }
        });
      },
    );
  }
}

class _EndSelectorSelectSetting extends StatefulWidget {
  const _EndSelectorSelectSetting({
    required this.title,
    required this.settingKey,
    required this.optionTranslation,
    this.onChanged,
    this.help,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
  });

  final String title;

  final String settingKey;

  final Map<String, String> optionTranslation;

  final VoidCallback? onChanged;

  final String? help;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  @override
  State<_EndSelectorSelectSetting> createState() =>
      _EndSelectorSelectSettingState();
}

class _EndSelectorSelectSettingState extends State<_EndSelectorSelectSetting> {
  @override
  Widget build(BuildContext context) {
    var options = widget.optionTranslation;
    var value = widget.comicId != null
        ? appdata.settings.getReaderSetting(
            widget.comicId!,
            widget.comicSource!,
            widget.settingKey,
          )
        : widget.useDeviceSettings
        ? appdata.settings.getDeviceReaderSetting(widget.settingKey)
        : appdata.settings[widget.settingKey];
    return ListTile(
      title: Row(
        children: [
          Expanded(
            child: _SettingLabel(
              title: widget.title,
              keys: [widget.settingKey],
              comicId: widget.comicId,
              sourceKey: widget.comicSource,
              useDeviceSettings: widget.useDeviceSettings,
              onReset: () {
                if (mounted) setState(() {});
                widget.onChanged?.call();
              },
            ),
          ),
          const SizedBox(width: 4),
          if (widget.help != null)
            Button.icon(
              size: 18,
              icon: const Icon(Icons.help_outline),
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (context) {
                    return ContentDialog(
                      title: "Help".tl,
                      content: Text(
                        widget.help!,
                      ).paddingHorizontal(16).fixWidth(double.infinity),
                      actions: [
                        Button.filled(
                          onPressed: context.pop,
                          child: Text("OK".tl),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
        ],
      ),
      trailing: Select(
        current: options[value],
        values: options.values.toList(),
        minWidth: 64,
        onTap: (index) {
          setState(() {
            var value = options.keys.elementAt(index);
            if (widget.comicId != null) {
              appdata.settings.setReaderSetting(
                widget.comicId!,
                widget.comicSource!,
                widget.settingKey,
                value,
              );
            } else if (widget.useDeviceSettings) {
              appdata.settings.setDeviceReaderSetting(widget.settingKey, value);
            } else {
              appdata.settings[widget.settingKey] = value;
            }
          });
          appdata.saveData();
          widget.onChanged?.call();
        },
      ),
    );
  }
}

class _SliderSetting extends StatefulWidget {
  const _SliderSetting({
    required this.title,
    required this.settingsIndex,
    required this.interval,
    required this.min,
    required this.max,
    this.onChanged,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
    this.description,
  });

  final String title;

  final String? description;

  final String settingsIndex;

  final double interval;

  final double min;

  final double max;

  final VoidCallback? onChanged;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  @override
  State<_SliderSetting> createState() => _SliderSettingState();
}

class _SliderSettingState extends State<_SliderSetting> {
  bool _needsSave = false;

  void _save() {
    if (!_needsSave) return;
    _needsSave = false;
    appdata.saveData();
  }

  @override
  void dispose() {
    _save();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var raw = widget.comicId != null
        ? appdata.settings.getReaderSetting(
            widget.comicId!,
            widget.comicSource!,
            widget.settingsIndex,
          )
        : widget.useDeviceSettings
        ? appdata.settings.getDeviceReaderSetting(widget.settingsIndex)
        : appdata.settings[widget.settingsIndex];
    // A key absent from the defaults (renamed setting, or a null copied in by
    // syncData, which doesn't filter them) used to throw here and take the whole
    // settings page down with it. Fall back instead.
    if (raw is! num) {
      Log.error(
        "Settings",
        "Slider setting '${widget.settingsIndex}' resolved to "
            "${raw == null ? 'null' : raw.runtimeType}; using min",
      );
      raw = widget.min;
    }
    var value = raw.toDouble().clamp(widget.min, widget.max).toDouble();
    // Decimal places needed to show the current step without float noise,
    // derived from the interval (0.1 -> 1 digit, 0.05 -> 2 digits, 1 -> 0).
    final fractionDigits = widget.interval >= 1
        ? 0
        : widget.interval.toString().split('.').last.length;
    return ListTile(
      title: _SettingLabel(
        title: widget.title,
        keys: [widget.settingsIndex],
        comicId: widget.comicId,
        sourceKey: widget.comicSource,
        useDeviceSettings: widget.useDeviceSettings,
        onReset: () {
          if (mounted) setState(() {});
          widget.onChanged?.call();
        },
      ),
      trailing: Text(
        value.toInt() == value
            ? value.toInt().toString()
            : value.toStringAsFixed(fractionDigits),
        style: ts.s12,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.description != null)
            Text(
              widget.description!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          Slider(
            value: value,
            onChanged: (value) {
              final steps = ((value - widget.min) / widget.interval).round();
              final snapped = double.parse(
                (widget.min + steps * widget.interval)
                    .clamp(widget.min, widget.max)
                    .toStringAsFixed(4),
              );
              final num stored = snapped == snapped.roundToDouble()
                  ? snapped.toInt()
                  : snapped;
              setState(() {
                _needsSave = true;
                if (widget.comicId != null) {
                  appdata.settings.setReaderSetting(
                    widget.comicId!,
                    widget.comicSource!,
                    widget.settingsIndex,
                    stored,
                  );
                } else if (widget.useDeviceSettings) {
                  appdata.settings.setDeviceReaderSetting(
                    widget.settingsIndex,
                    stored,
                  );
                } else {
                  appdata.settings[widget.settingsIndex] = stored;
                }
              });
              widget.onChanged?.call();
            },
            onChangeEnd: (_) => _save(),
            divisions: ((widget.max - widget.min) / widget.interval).toInt(),
            min: widget.min,
            max: widget.max,
          ).withLocalOverlay(),
        ],
      ),
    );
  }
}

class _PopupWindowSetting extends StatelessWidget {
  const _PopupWindowSetting({
    required this.title,
    required this.builder,
    this.subtitle,
  });

  final Widget Function() builder;

  final String title;

  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: const Icon(Icons.arrow_right),
      onTap: () {
        showPopUpWidget(App.rootContext, builder());
      },
    );
  }
}

class _MultiPagesFilter extends StatefulWidget {
  const _MultiPagesFilter({
    required this.title,
    required this.settingsIndex,
    required this.pages,
  });

  final String title;

  final String settingsIndex;

  // key - name
  final Map<String, String> pages;

  @override
  State<_MultiPagesFilter> createState() => _MultiPagesFilterState();
}

class _MultiPagesFilterState extends State<_MultiPagesFilter> {
  late List<String> keys;

  @override
  void initState() {
    keys = List.from(appdata.settings[widget.settingsIndex]);
    keys.remove("");
    super.initState();
  }

  @override
  void dispose() {
    super.dispose();
    Future.microtask(() {
      updateSetting();
    });
  }

  var reorderWidgetKey = UniqueKey();
  var scrollController = ScrollController();
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    var tiles = keys.map((e) => buildItem(e)).toList();

    var view = ReorderableBuilder<String>(
      key: reorderWidgetKey,
      scrollController: scrollController,
      longPressDelay: App.isDesktop
          ? const Duration(milliseconds: 100)
          : const Duration(milliseconds: 500),
      dragChildBoxDecoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainer,
        boxShadow: const [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 5,
            offset: Offset(0, 2),
            spreadRadius: 2,
          ),
        ],
      ),
      onReorder: (reorderFunc) {
        setState(() {
          keys = List.from(reorderFunc(keys));
        });
      },
      children: tiles,
      builder: (children) {
        return GridView(
          key: _key,
          controller: scrollController,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 1,
            mainAxisExtent: 48,
          ),
          children: children,
        );
      },
    );

    return PopUpWidgetScaffold(
      title: widget.title,
      tailing: [
        if (canAddMore)
          TextButton.icon(
            label: Text("Add".tl),
            icon: const Icon(Icons.add),
            onPressed: showAddDialog,
          ),
      ],
      body: keys.isEmpty ? buildEmpty() : view,
    );
  }

  // Stale keys of removed sources don't count toward what is left to add.
  bool get canAddMore => widget.pages.keys.any((k) => !keys.contains(k));

  Widget buildEmpty() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.playlist_add,
            size: 64,
            color: context.colorScheme.outline,
          ),
          const SizedBox(height: 16),
          Text("No items".tl, style: ts.s16),
          if (canAddMore) ...[
            const SizedBox(height: 24),
            FilledButton.icon(
              icon: const Icon(Icons.add),
              label: Text("Add".tl),
              onPressed: showAddDialog,
            ),
          ],
        ],
      ),
    );
  }

  Widget buildItem(String key) {
    Widget removeButton = Padding(
      padding: const EdgeInsets.only(right: 8),
      child: IconButton(
        onPressed: () {
          setState(() {
            keys.remove(key);
          });
        },
        icon: const Icon(Icons.delete_outline),
      ),
    );

    return ListTile(
      title: Text(widget.pages[key] ?? "(Invalid) $key"),
      key: Key(key),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [removeButton, const Icon(Icons.drag_handle)],
      ),
    );
  }

  void showAddDialog() {
    var canAdd = <String, String>{};
    widget.pages.forEach((key, value) {
      if (!keys.contains(key)) {
        canAdd[key] = value;
      }
    });
    var selected = <String>[];
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return ContentDialog(
              title: "Add".tl,
              // Cap the list so the buttons stay on screen with many entries.
              content: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (context.height * 0.6).clamp(160.0, 480.0),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: canAdd.entries
                        .map(
                          (e) => CheckboxListTile(
                            value: selected.contains(e.key),
                            title: Text(e.value),
                            key: Key(e.key),
                            onChanged: (value) {
                              setState(() {
                                if (value!) {
                                  selected.add(e.key);
                                } else {
                                  selected.remove(e.key);
                                }
                              });
                            },
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
              actions: [
                if (selected.length < canAdd.length)
                  TextButton(
                    child: Text("Select All".tl),
                    onPressed: () {
                      setState(() {
                        selected = canAdd.keys.toList();
                      });
                    },
                  )
                else
                  TextButton(
                    child: Text("Deselect All".tl),
                    onPressed: () {
                      setState(() {
                        selected.clear();
                      });
                    },
                  ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: selected.isNotEmpty
                      ? () {
                          this.setState(() {
                            keys.addAll(selected);
                          });
                          Navigator.pop(context);
                        }
                      : null,
                  child: Text("Add".tl),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void updateSetting() {
    appdata.settings[widget.settingsIndex] = keys;
    appdata.saveData();
  }
}

class _CallbackSetting extends StatelessWidget {
  const _CallbackSetting({
    required this.title,
    required this.callback,
    required this.actionTitle,
    this.subtitle,
  });

  final String title;

  final String? subtitle;

  final VoidCallback callback;

  final String actionTitle;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: TextButton(onPressed: callback, child: Text(actionTitle)),
      onTap: callback,
    );
  }
}
