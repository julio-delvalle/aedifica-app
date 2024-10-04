import 'package:flutter/material.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';

class LegoBuildCard extends StatelessWidget{
  final LegoBuild legoBuild;
  const LegoBuildCard({required this.legoBuild});

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 3,
      margin: EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.hardEdge,
      child: InkWell(
        splashColor: Theme.of(context).colorScheme.primary.withAlpha(30),
        onTap: () {},
        child: ListTile(
          leading: legoBuild.cover != null ? ClipRRect(
            borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
            child: legoBuild.cover!,
          ) : ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.network(
                'https://siman.vtexassets.com/arquivos/ids/5403797-800-800?v=638488161589300000&width=800&height=800&aspect=true',
                fit: BoxFit.cover,
                width: 100,
                height: 100,
              ),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      legoBuild.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    SizedBox(height: 4),
                    Text(
                      '${legoBuild.numPieces} pieces',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ],
          ),
          trailing: Icon(Icons.chevron_right),
        ),
      ),
    );
  }
}