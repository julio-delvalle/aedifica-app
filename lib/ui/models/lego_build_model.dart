import 'package:flutter/material.dart';

class LegoBuild{
  final int id;
  // final int code;
  final String name;  
  final String description;
  final String? coverImage;
  final String? originalUrl;
  final String? manualUrl;
  final int numPieces;

  const LegoBuild({required this.id, required this.name, required this.description, this.coverImage, this.originalUrl, this.manualUrl, required this.numPieces});
  
}