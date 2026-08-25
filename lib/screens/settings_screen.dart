import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../model/model_paths.dart';
import '../model/settings_provider.dart';
import '../llm/llm_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _mmprojExists = false;

  @override
  void initState() {
    super.initState();
    _checkMmproj();
  }

  Future<void> _checkMmproj() async {
    final exists = await ModelPaths.mmprojExists();
    if (mounted) {
      setState(() => _mmprojExists = exists);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          TextButton(
            onPressed: () {
              settings.resetToDefaults();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Settings reset to defaults')),
              );
            },
            child: const Text('Reset'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Model section
          _buildSectionHeader('Model'),
          _buildInfoTile(
            'Model Path',
            ModelPaths.modelPath,
            icon: Icons.folder,
          ),
          
          const SizedBox(height: 24),

          // Generation Parameters
          _buildSectionHeader('Generation Parameters'),
          
          _buildSliderTile(
            'Context Size',
            'Number of tokens in context window',
            settings.contextSize.toDouble(),
            512,
            8192,
            (v) => settings.contextSize = v.round(),
            valueLabel: '${settings.contextSize}',
            divisions: 15,
          ),
          
          _buildSliderTile(
            'Threads',
            'CPU threads for inference',
            settings.threads.toDouble(),
            1,
            8,
            (v) => settings.threads = v.round(),
            valueLabel: '${settings.threads}',
            divisions: 7,
          ),
          
          _buildSliderTile(
            'Temperature',
            'Randomness of output (0 = deterministic)',
            settings.temperature,
            0,
            2,
            (v) => settings.temperature = v,
            valueLabel: settings.temperature.toStringAsFixed(2),
          ),
          
          _buildSliderTile(
            'Top P',
            'Nucleus sampling threshold',
            settings.topP,
            0,
            1,
            (v) => settings.topP = v,
            valueLabel: settings.topP.toStringAsFixed(2),
          ),
          
          _buildSliderTile(
            'Repeat Penalty',
            'Penalty for repeated tokens',
            settings.repeatPenalty,
            1,
            2,
            (v) => settings.repeatPenalty = v,
            valueLabel: settings.repeatPenalty.toStringAsFixed(2),
          ),
          
          _buildSliderTile(
            'Max Tokens',
            'Maximum tokens to generate',
            settings.maxTokens.toDouble(),
            128,
            4096,
            (v) => settings.maxTokens = v.round(),
            valueLabel: '${settings.maxTokens}',
            divisions: 31,
          ),

          const SizedBox(height: 24),

          // System Prompt
          _buildSectionHeader('System Prompt'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF313244),
              borderRadius: BorderRadius.circular(12),
            ),
            child: TextField(
              controller: TextEditingController(text: settings.systemPrompt),
              maxLines: 4,
              decoration: const InputDecoration(
                border: InputBorder.none,
                hintText: 'Enter system prompt...',
              ),
              onChanged: (v) => settings.systemPrompt = v,
            ),
          ),

          const SizedBox(height: 24),

          // UI Settings
          _buildSectionHeader('Display'),
          
          SwitchListTile(
            title: const Text('Show Token Metrics'),
            subtitle: const Text('Display speed stats below assistant messages'),
            value: settings.showTokenMetrics,
            onChanged: (v) => settings.showTokenMetrics = v,
          ),
          
          SwitchListTile(
            title: const Text('Performance Overlay'),
            subtitle: const Text('Show RAM/CPU usage during generation'),
            value: settings.perfOverlayEnabled,
            onChanged: (v) => settings.perfOverlayEnabled = v,
          ),

          const SizedBox(height: 24),

          // Vision Mode
          _buildSectionHeader('Vision Mode'),
          
          if (!_mmprojExists)
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.orange.withOpacity(0.2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.withOpacity(0.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.info_outline, color: Colors.orange, size: 20),
                      SizedBox(width: 8),
                      Text(
                        'Vision Not Available',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.orange,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ModelPaths.visionSetupInstructions,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey[400],
                    ),
                  ),
                ],
              ),
            ),
          
          SwitchListTile(
            title: const Text('Enable Vision Mode'),
            subtitle: Text(
              _mmprojExists
                  ? 'Process images with multimodal model'
                  : 'Requires mmproj.gguf file',
            ),
            value: settings.visionEnabled,
            onChanged: _mmprojExists ? (v) => settings.visionEnabled = v : null,
          ),

          const SizedBox(height: 24),

          // Reload Model button
          _buildSectionHeader('Model Control'),
          ElevatedButton.icon(
            onPressed: () async {
              final llmService = context.read<LlmService>();
              
              // Show loading dialog
              showDialog(
                context: context,
                barrierDismissible: false,
                builder: (ctx) => const AlertDialog(
                  content: Row(
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(width: 16),
                      Text('Reloading model...'),
                    ],
                  ),
                ),
              );

              try {
                // Free existing model
                await llmService.freeModel();

                // Check for mmproj
                String? mmprojPath;
                if (settings.visionEnabled && await ModelPaths.mmprojExists()) {
                  mmprojPath = ModelPaths.mmprojPath;
                }

                // Reload with new settings
                final success = await llmService.initModel(
                  modelPath: ModelPaths.modelPath,
                  contextSize: settings.contextSize,
                  threads: settings.threads,
                  seed: settings.seed,
                  mmprojPath: mmprojPath,
                );

                if (mounted) {
                  Navigator.pop(context); // Close dialog
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(success
                          ? 'Model reloaded successfully'
                          : 'Failed to reload model'),
                      backgroundColor: success ? Colors.green : Colors.red,
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Error: $e'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              }
            },
            icon: const Icon(Icons.refresh),
            label: const Text('Reload Model with Current Settings'),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
          ),

          const SizedBox(height: 32),

          // About section
          _buildSectionHeader('About'),
          _buildInfoTile(
            'App',
            'DarkIdol Offline Chat v1.0.0',
            icon: Icons.info_outline,
          ),
          _buildInfoTile(
            'Engine',
            'llama.cpp',
            icon: Icons.memory,
          ),
          _buildInfoTile(
            'Model',
            'DarkIdol-Llama-3.1-8B-Instruct-1.2-Uncensored (Q4_K_M)',
            icon: Icons.psychology,
          ),

          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.bold,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildInfoTile(String title, String value, {IconData? icon}) {
    return ListTile(
      leading: icon != null ? Icon(icon, size: 20) : null,
      title: Text(title),
      subtitle: SelectableText(
        value,
        style: TextStyle(color: Colors.grey[400], fontSize: 12),
      ),
      contentPadding: EdgeInsets.zero,
    );
  }

  Widget _buildSliderTile(
    String title,
    String subtitle,
    double value,
    double min,
    double max,
    Function(double) onChanged, {
    String? valueLabel,
    int? divisions,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(title),
          subtitle: Text(subtitle, style: TextStyle(color: Colors.grey[500], fontSize: 12)),
          trailing: Text(
            valueLabel ?? value.toString(),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          contentPadding: EdgeInsets.zero,
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}
