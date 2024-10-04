import 'package:flutter/material.dart';
import 'package:camera_test_app/ui/models/saved_collection_model.dart';

class SavedCollectionCard extends StatelessWidget {
  final SavedCollection savedCollection;

  const SavedCollectionCard({required this.savedCollection});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {},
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
              child: savedCollection.cover != null ? ClipRRect(
                borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
                child: savedCollection.cover!,
              ) : ClipRRect(
                  child: Image.network(
                    'https://siman.vtexassets.com/arquivos/ids/5403797-800-800?v=638488161589300000&width=800&height=800&aspect=true',
                    fit: BoxFit.cover,
                  ),
              ),
            ),
            new Padding(
              padding: EdgeInsets.fromLTRB(6, 6, 6, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Text(
                    savedCollection.name,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18.0,
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
            ),
          ),
        ],
      ),
    ),
    );
  }
}
