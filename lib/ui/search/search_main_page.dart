import 'package:camera_test_app/dummy_data/dummy_lego_models.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/widgets/lego_build_card.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';



class SearchMainPage extends StatefulWidget {
  const SearchMainPage({super.key});

  @override
  State<SearchMainPage> createState() => _SearchMainPageState();
}

class _SearchMainPageState extends State<SearchMainPage> {
  late Future<List<dynamic>> _future;


  @override
  void initState() {
    super.initState();
    // Initialize the future in initState
    _loadData();
  }

  Future<void> _loadData() async {
    _future = Supabase.instance.client.from('lego_models').select('id, name');
    setState(() {});
  }
         
  List<LegoBuild> legoBuilds = dummyLegoBuilds;
  bool isDark = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Buscar'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SearchAnchor(
              builder: (BuildContext context, SearchController controller) {
                return SearchBar(
                  controller: controller,
              padding: const MaterialStatePropertyAll<EdgeInsets>(
                  EdgeInsets.symmetric(horizontal: 16.0)),
              onTap: () {
                controller.openView();
              },
              onChanged: (_) {
                controller.openView();
              },
              leading: const Icon(Icons.search),
            );
          }, suggestionsBuilder:
                  (BuildContext context, SearchController controller) {
            return List<ListTile>.generate(5, (int index) {
              final String item = 'item $index';
              return ListTile(
                title: Text(item),
                onTap: () {
                  setState(() {
                    controller.closeView(item);
                  });
                },
              );
            });
          }),
          const SizedBox(height:15),
          const Divider(
            height: 20,
            thickness: 1,
            color: Colors.grey,
          ),
          const Text('Recomendaciones', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold), textAlign: TextAlign.left),
          Expanded(
            child: FutureBuilder<List<dynamic>>(
              future: _future,
              builder: (context, snapshot) {
                print(snapshot);
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                if (snapshot.hasError) {
                  return Center(child: Text('Error: ${snapshot.error}'));
                }

                if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return const Center(child: Text('No data available'));
                }

                final legoModels = snapshot.data!;
                return ListView.builder(
                  itemCount: legoModels.length,
                  itemBuilder: ((context, index) {
                    final legoModel = legoModels[index];
                    return ListTile(
                      title: Text('${legoModel['id']}: ${legoModel['name']}'),
                    );
                  }),
                );
              },
            )
          ),
        ],
      ),
      ),
    ),
    );
  }
}
