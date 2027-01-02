import 'package:flutter/material.dart';

/// Dashboard presentation only; order and pause state are owned by the API.
({Color background, Color foreground, Color badge}) dashboardPlanStatusColors(
  String status,
) => switch (status) {
  'PENDING' || 'PENDING_APPROVAL' => (
    background: const Color(0xFF7658B2),
    foreground: Colors.white,
    badge: const Color(0xFF4F387F),
  ),
  'PAUSED' || 'ON_HOLD' || 'PAUSE_REQUESTED' || 'PAUSE_SCHEDULED' => (
    background: const Color(0xFFC18A32),
    foreground: Colors.white,
    badge: const Color(0xFF7D5A21),
  ),
  'COMPLETED' => (
    background: const Color(0xFF477D98),
    foreground: Colors.white,
    badge: const Color(0xFF2E5163),
  ),
  'CANCELLED' || 'REJECTED' => (
    background: const Color(0xFFB75050),
    foreground: Colors.white,
    badge: const Color(0xFF773434),
  ),
  _ => (
    background: const Color(0xFF267B58),
    foreground: Colors.white,
    badge: const Color(0xFF195039),
  ),
};
