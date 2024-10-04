import 'package:flutter/material.dart';

class SavedCollection{
  final int id;
  final String name;
  final String description;
  final Image? cover;

  const SavedCollection({required this.id, required this.name, required this.description, this.cover});
}