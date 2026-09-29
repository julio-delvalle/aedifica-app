import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/ui/legoModelDetail/lego_model_detail_page.dart';
import 'package:flutter/material.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';

class LegoBuildCard extends StatelessWidget {
  final LegoBuild legoBuild;
  const LegoBuildCard({required this.legoBuild});

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 3,
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.hardEdge,
      child: InkWell(
        splashColor: Theme.of(context).colorScheme.primary.withAlpha(30),
        onTap: () {
          Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (context) =>
                      LegoModelDetailPage(legoBuild: legoBuild)));
        },
        child: SizedBox(
          // Added SizedBox to control the card height
          height: 150, // Adjust this value as needed
          child: Row(
            // Changed from ListTile to Row for better control
            children: [
              // Image container
              SizedBox(
                width: 120,
                height: 120,
                child: ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(4)),
                  child: CachedNetworkImage(
                    imageUrl:
                        AppConfig.catalogAssetUrl(legoBuild.coverImagePath),
                    fit: BoxFit.contain,
                    placeholder: (context, url) => const Center(
                      child: CircularProgressIndicator(),
                    ),
                    errorWidget: (context, url, error) =>
                        const Icon(Icons.error),
                  ),
                ),
              ),
              const SizedBox(width: 16), // Spacing between image and text
              // Content
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        legoBuild.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${legoBuild.numPieces} piezas',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
              // Trailing icon
              const Padding(
                padding: EdgeInsets.all(8.0),
                child: Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
