import 'package:flutter/material.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/ui/models/saved_collection_model.dart';
import 'package:camera_test_app/ui/savedModels/collection_detail_page.dart';

class SavedCollectionCard extends StatelessWidget {
  final SavedCollection savedCollection;

  const SavedCollectionCard({required this.savedCollection, Key? key})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        // Navigate to CollectionDetailPage when tapped
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) =>
                CollectionDetailPage(collection: savedCollection),
          ),
        );
      },
      child: Card(
        elevation: 1.0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10.0),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            AspectRatio(
              aspectRatio: 18.0 / 12.0,
              child: savedCollection.coverImage != null
                  ? ClipRRect(
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(4)),
                      child: Image.network(
                        savedCollection.coverImage!,
                        fit: BoxFit.fitHeight,
                      ),
                    )
                  : ClipRRect(
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(4)),
                      child: Image.network(
                        AppConfig.catalogAssetUrl(null),
                        fit: BoxFit.fitHeight,
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Text(
                    savedCollection.name,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18.0,
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  // Optionally include the description
                  // Text(
                  //   savedCollection.description,
                  //   overflow: TextOverflow.ellipsis,
                  //   maxLines: 1,
                  //   textAlign: TextAlign.center,
                  //   style: TextStyle(
                  //     fontSize: 14.0,
                  //     color: Colors.grey,
                  //   ),
                  // ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
