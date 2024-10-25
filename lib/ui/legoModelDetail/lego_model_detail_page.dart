import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:url_launcher/url_launcher.dart';

class LegoModelDetailPage extends StatelessWidget {
  final LegoBuild legoBuild;
  final Color backgroundColor = const Color.fromARGB(255, 237, 214, 198); 

  const LegoModelDetailPage({
    super.key,
    required this.legoBuild,
  });

  Future<void> _openBuildUrl() async {
    final Uri url = Uri.parse(legoBuild.originalUrl!); // Assuming buyUrl is the property name
    print(url);
    try {
      if (!await launchUrl(
        url,
        mode: LaunchMode.externalApplication, // Opens in external browser
      )) {
        throw Exception('Could not launch $url');
      }
    } catch (e) {
      // Handle error - you might want to show a snackbar or dialog
      debugPrint('Error launching URL: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: backgroundColor, 
        title: const Text('Detalle'),
        elevation: 4, // Add shadow
        shadowColor: Colors.black.withOpacity(0.3),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Image section
          AspectRatio(
            aspectRatio: 1,
            child: CachedNetworkImage(
              imageUrl: legoBuild.coverImage!,
              fit: BoxFit.contain,
              placeholder: (context, url) => const Center(
                child: CircularProgressIndicator(),
              ),
              errorWidget: (context, url, error) => const Icon(Icons.error),
            ),
          ),
          
           // Product details with background color
          Expanded(
            child: Container(
              color: backgroundColor, 
              width: double.infinity,
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            legoBuild.name,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          // const Spacer(), /// PARA AGREGAR UN TEXTO A LA DERECHA
                          // Text(
                          //   '\$0.00',
                          //   style: const TextStyle(
                          //     fontSize: 24,
                          //     fontWeight: FontWeight.bold,
                          //     color: Colors.blue,
                          //   ),
                          // ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '100 pieces',
                        style: TextStyle(
                          fontSize: 16,
                          color: Colors.grey[600],
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Descripción',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        legoBuild.description.isEmpty ? 'Aún no hay descripción del modelo' : legoBuild.description,
                        style: TextStyle(
                          fontSize: 16,
                          color: Colors.grey[600],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        color: backgroundColor, 
        padding: const EdgeInsets.all(16.0),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () {},
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  side: const BorderSide(color: Colors.black),
                ),
                child: const Text(
                  'GUARDAR',
                  style: TextStyle(color: Colors.black),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ElevatedButton(
                onPressed: _openBuildUrl,
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  backgroundColor: Colors.black,
                ),
                child: const Text(
                  'CONSTRUIR',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}