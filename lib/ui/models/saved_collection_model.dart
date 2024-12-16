class SavedCollection {
  final int id;
  final String name;
  final String description;
  final String? coverImage; // Added coverImage field

  SavedCollection({
    required this.id,
    required this.name,
    required this.description,
    this.coverImage,
  });
}