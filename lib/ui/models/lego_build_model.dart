import 'package:flutter/material.dart';

class LegoBuild{
  final int id;
  // final int code;
  final String name;  
  final String? imageUrl;
  final String description;
  final int numPieces;

  const LegoBuild({required this.id, required this.name, this.imageUrl, required this.description, required this.numPieces});
  
}