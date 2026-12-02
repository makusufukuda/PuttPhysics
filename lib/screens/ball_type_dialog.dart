import 'package:flutter/material.dart';

import '../models/ball_type.dart';

class BallTypeDialog extends StatelessWidget {
  const BallTypeDialog({super.key});

  static Future<BallType?> select(BuildContext context) {
    return showDialog<BallType>(
      context: context,
      builder: (_) => const BallTypeDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('ボールの種類を選択'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('計測に使用するボールを選択してください。'),
          const SizedBox(height: 16),
          _buildOption(
            context,
            type: BallType.redYellow,
            description: '従来の色認識方式',
          ),
          const SizedBox(height: 12),
          _buildOption(
            context,
            type: BallType.white,
            description: '円弧フィッティング方式',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
      ],
    );
  }

  Widget _buildOption(
    BuildContext context, {
    required BallType type,
    required String description,
  }) {
    final isWhite = type == BallType.white;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isWhite ? Colors.white : null,
            gradient: isWhite
                ? null
                : const LinearGradient(
                    colors: [
                      Colors.red,
                      Colors.red,
                      Colors.yellow,
                      Colors.yellow,
                    ],
                    stops: [0.0, 0.5, 0.5, 1.0],
                  ),
            border: Border.all(color: Colors.grey, width: 1),
          ),
        ),
        title: Text(type.label),
        subtitle: Text(description),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).pop(type),
      ),
    );
  }
}
