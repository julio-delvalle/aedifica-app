import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_cached_pdfview/flutter_cached_pdfview.dart';

class LegoModelDetailPage extends StatefulWidget {
  final LegoBuild legoBuild;

  const LegoModelDetailPage({
    super.key,
    required this.legoBuild,
  });

  @override
  State<LegoModelDetailPage> createState() => _LegoModelDetailPageState();
}

class _LegoModelDetailPageState extends State<LegoModelDetailPage> {
  final Color backgroundColor = const Color.fromARGB(255, 237, 214, 198); 
  late Future<List<dynamic>> _futureModelPieces;


  //Init state:
  @override
  void initState() {
    super.initState();
    // Initialize the future in initState
    _fetchPieces();
  }


  

  Future<void> _openBuildUrl() async {
    if (widget.legoBuild.manualUrl != null) {
      final String pdfUrl = AppConfig.getFullImageUrl(widget.legoBuild.manualUrl!);
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(
              title: const Text('Manual'),
            ),
            body: PDF(
              enableSwipe: true,
              swipeHorizontal: true,
              autoSpacing: false,
              pageFling: true,
              fitPolicy: FitPolicy.BOTH,
              backgroundColor: backgroundColor,
              onError: (error) {
                debugPrint('Error loading PDF: $error');
              },
              onPageError: (page, error) {
                debugPrint('Error loading page $page: $error');
              },
            ).cachedFromUrl(pdfUrl),
          ),
        ),
      );
    } else {
      debugPrint('No manual URL available');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No hay manual disponible')),
      );
    }
  }

  Future<void> _fetchPieces() async {
    // print(widget.legoBuild.id);
    _futureModelPieces = Supabase.instance.client
        .from('lego_model_pieces')
        .select('*, lego_pieces(id, description, image_path)')
        .eq('model_id', widget.legoBuild.id);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async {
        // Clear cache and fetch data again
        await _fetchPieces();
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: backgroundColor, 
          title: const Text('Detalle'),
          elevation: 4, // Add shadow
          shadowColor: Colors.black.withOpacity(0.3),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [        
             // Product details with background color
            Expanded(
              child: Container(
                color: backgroundColor, 
                width: double.infinity,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Image section
                        AspectRatio(
                          aspectRatio: 1,
                          child: CachedNetworkImage(
                            imageUrl: widget.legoBuild.coverImage!,
                            fit: BoxFit.contain,
                            placeholder: (context, url) => const Center(
                              child: CircularProgressIndicator(),
                            ),
                            errorWidget: (context, url, error) => const Icon(Icons.error),
                          ),
                        ),
                        Row(
                          children: [
                            Text(
                              widget.legoBuild.name,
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
                          '${widget.legoBuild.numPieces} piezas',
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
                          widget.legoBuild.description.isEmpty ? 'Aún no hay descripción del modelo' : widget.legoBuild.description,
                          style: TextStyle(
                            fontSize: 16,
                            color: Colors.grey[600],
                          ),
                        ),

                        //Aquí para poner las piezas

                        const SizedBox(height: 24),
                        const Text(
                          'Piezas necesarias',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        FutureBuilder<List<dynamic>>(
                          future: _futureModelPieces,
                          builder: (context, snapshot) {
                            // print(snapshot);
                            if (snapshot.connectionState == ConnectionState.waiting) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }

                            if (snapshot.hasError) {
                              return Text('Error: ${snapshot.error}');
                            }

                            if (!snapshot.hasData || snapshot.data!.isEmpty) {
                              return const Text('No hay información de piezas disponible');
                            }

                            return Column(
                              children: snapshot.data!.map((piece) {
                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    children: [
                                      CachedNetworkImage(
                                        imageUrl: AppConfig.getFullImageUrl(piece['lego_pieces']['image_path']),
                                        width: 80,
                                        height: 80,
                                        fit: BoxFit.contain,
                                        placeholder: (context, url) => const Center(
                                          child: CircularProgressIndicator(),
                                        ),
                                        errorWidget: (context, url, error) => const Icon(Icons.error),
                                      ),
                                      const Spacer(),
                                      Text(
                                        'Pieza ${piece['piece_id']}',  // Or piece['pieces']['name'] if you have a pieces table
                                        style: const TextStyle(fontSize: 16),
                                      ),
                                      const Spacer(),
                                      Text(
                                        'x${piece['quantity']}',
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const Spacer(),
                                    ],
                                  ),
                                );
                              }).toList(),
                            );
                          },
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
      ),
    );
  }
}