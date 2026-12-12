import 'package:flutter/material.dart';

import 'app_theme.dart';

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key}); final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -.25));
}

class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key}); final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 10, letterSpacing: 1.15, fontWeight: FontWeight.w600, color: AppColors.faint));
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key}); final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 27, letterSpacing: -.8, fontWeight: FontWeight.w600, color: AppColors.text));
}

class SupportingText extends StatelessWidget {
  const SupportingText(this.text, {super.key}); final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 13, color: AppColors.muted, height: 1.48));
}

class OutlineAction extends StatelessWidget {
  const OutlineAction({super.key, required this.label, required this.icon, required this.onPressed, this.danger = false});
  final String label; final IconData icon; final VoidCallback? onPressed; final bool danger;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(onPressed: onPressed, icon: Icon(icon, size: 18), label: Text(label),
    style: OutlinedButton.styleFrom(foregroundColor: danger ? AppColors.red : AppColors.text,
      side: BorderSide(color: danger ? AppColors.red.withOpacity(.38) : AppColors.border),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))));
}

class EmptyStateCard extends StatelessWidget {
  const EmptyStateCard({super.key, required this.icon, required this.title, required this.description, this.action});
  final IconData icon; final String title; final String description; final Widget? action;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(17)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 22, color: AppColors.accent), const SizedBox(height: 12),
      Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)), const SizedBox(height: 6),
      Text(description, style: const TextStyle(fontSize: 12, color: AppColors.muted, height: 1.5)),
      if (action != null) ...[const SizedBox(height: 14), action!],
    ]));
}

class InfoCard extends StatelessWidget {
  const InfoCard({super.key, required this.children}); final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 14),
    decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
    child: Column(children: [for (var i = 0; i < children.length; i++) ...[
      if (i > 0) const Divider(height: 1), children[i],
    ]]));
}

class InfoLine extends StatelessWidget {
  const InfoLine({super.key, required this.label, required this.value}); final String label; final String value;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 12))),
      const SizedBox(width: 12), Flexible(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(color: AppColors.text, fontSize: 12))),
    ]));
}

