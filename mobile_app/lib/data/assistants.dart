import 'package:flutter/material.dart';

/// The two assistants of SmartPlant. They share the same search engine over
/// the plant's documents, and differ by their documents, their tools and what
/// they may prepare for you to approve.
enum Assistant {
  safedoc(
    title: 'SafeDoc',
    role: 'Sécurité chimique et au poste de travail',
    description: 'Fiches de données de sécurité, pictogrammes de danger, '
        'équipements de protection et règles du site.',
    icon: Icons.health_and_safety_outlined,
    selectedIcon: Icons.health_and_safety,
    color: Color(0xFF00843D),
    pictogram: Icons.verified_user,
    welcome: 'Une question de sécurité ?',
    intro: 'Je réponds à partir des fiches de données de sécurité et des règles du site, '
        "en citant mes sources. Photographiez une étiquette pour que j'identifie ses pictogrammes.",
    capabilities: ["Photo d'étiquette", 'Fiches de sécurité', "Déclaration d'incident"],
    questions: [
      "Quels équipements de protection pour manipuler de l'acide sulfurique ?",
      "Peut-on stocker l'acétone à côté d'un produit oxydant ?",
      'Que faire en cas de projection de soude dans les yeux ?',
      'Que signifie le pictogramme avec une flamme ?',
    ],
  ),
  maintidoc(
    title: 'MaintiDoc',
    role: 'Maintenance des équipements',
    description: "Manuels, schémas et codes d'alarme, historique des interventions "
        'et tickets de maintenance.',
    icon: Icons.build_outlined,
    selectedIcon: Icons.build,
    color: Color(0xFF005EB8),
    pictogram: Icons.build,
    welcome: 'Une alarme, une panne ?',
    intro: 'Je réponds à partir des manuels de maintenance et je cite les pages et les figures. '
        "Je consulte l'historique d'un équipement et je prépare un ticket, que vous validez.",
    capabilities: ['Photo du panneau', 'Pages et figures', 'Tickets validés'],
    questions: [
      "Que signifie l'alarme AL-01 ?",
      'Le disque B03 a-t-il un antécédent ?',
      'Quelle procédure suivre en cas de perte de chemin ?',
      "Que faut-il vérifier avant d'ouvrir un ticket ?",
    ],
  );

  const Assistant({
    required this.title,
    required this.role,
    required this.description,
    required this.icon,
    required this.selectedIcon,
    required this.color,
    required this.pictogram,
    required this.welcome,
    required this.intro,
    required this.capabilities,
    required this.questions,
  });

  final String title;
  final String role;
  final String description;
  final IconData icon;
  final IconData selectedIcon;

  /// The color of its sign: green of "safe condition" signs for SafeDoc,
  /// blue of "mandatory action" signs for MaintiDoc.
  final Color color;

  /// The white symbol drawn on its sign.
  final IconData pictogram;

  /// MaintiDoc's symbol sits in a white disc, like on mandatory action signs.
  bool get roundSign => this == Assistant.maintidoc;

  /// Title of an empty conversation.
  final String welcome;
  final String intro;

  /// What the assistant can do, shown as short labels.
  final List<String> capabilities;

  /// Example questions offered in an empty conversation.
  final List<String> questions;

  /// The assistant saved under [id], such as "safedoc".
  static Assistant? fromId(String? id) => Assistant.values.asNameMap()[id];
}
