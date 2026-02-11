import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'dart:async';
import 'package:http/http.dart' as http;

void main() {
  runApp(MyApp());
}

class MyApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gestor de Plantas',
      theme: ThemeData(primarySwatch: Colors.green),
      home: HomePage(),
    );
  }
}

// Perfiles de humedad
Map<String, List<int>> perfilesHumedad = {
  "muy_rapida_8_9": [70, 65, 60, 55, 50, 45, 40, 35, 30],
  "rapida_9_10": [70, 65, 60, 55, 50, 45, 40, 35, 35, 30],
  "estandar_10_11": [70, 65, 60, 60, 55, 50, 45, 40, 40, 35, 30],
  "lenta_11_12": [70, 65, 60, 60, 55, 50, 45, 45, 40, 40, 35, 30],
};

const String perfilHumedadPorDefecto = 'muy_rapida_8_9';

int humedadRecomendada(String perfil, int semanaActual) {
  var lista = perfilesHumedad[perfil];
  if (lista == null) return 0;
  if (semanaActual < 0) return lista.first;
  if (semanaActual >= lista.length) return lista.last;
  return lista[semanaActual];
}

// Modelo Planta
class Planta {
  String nombre;
  DateTime fechaPlantacion;
  String vida;
  Color color;

  Planta(
      {required this.nombre,
      required this.fechaPlantacion,
      required this.vida,
      this.color = Colors.green});

  Map<String, dynamic> toJson() => {
        'nombre': nombre,
        'fechaPlantacion': fechaPlantacion.toIso8601String(),
        'vida': vida,
        'color': color.value
      };

  factory Planta.fromJson(Map<String, dynamic> json) => Planta(
      nombre: json['nombre']?.toString() ?? 'Sin nombre',
      fechaPlantacion: DateTime.tryParse(json['fechaPlantacion']?.toString() ?? '') ??
          DateTime.now(),
      vida: perfilesHumedad.containsKey(json['vida']) ? json['vida'] : perfilHumedadPorDefecto,
      color: _parseColor(json['color']));

  static Color _parseColor(dynamic colorValue) {
    if (colorValue is int) return Color(colorValue);
    if (colorValue is num) return Color(colorValue.toInt());
    if (colorValue is String) {
      final parsed = int.tryParse(colorValue);
      if (parsed != null) return Color(parsed);
    }
    return Colors.green;
  }

  List<int> get perfilVida =>
      perfilesHumedad[vida] ?? perfilesHumedad[perfilHumedadPorDefecto]!;

  int semanaActual() {
    final dias = DateTime.now().difference(fechaPlantacion).inDays;
    return ((dias / 7).floor()).clamp(0, perfilVida.length - 1);
  }

  double progresoVida() {
    final totalSemanas = perfilVida.length;
    return (semanaActual() + 1) / totalSemanas;
  }

  int humedadActual() => humedadRecomendada(vida, semanaActual());
}

// Modelo Secado
class PlantaSecado {
  String nombre;
  DateTime fechaInicio;
  int diasTranscurridos;
  String fase;
  Color color;

  PlantaSecado(
      {required this.nombre,
      required this.fechaInicio,
      this.diasTranscurridos = 0,
      this.fase = "Secado",
      this.color = Colors.green});

  Map<String, dynamic> toJson() => {
        'nombre': nombre,
        'fechaInicio': fechaInicio.toIso8601String(),
        'diasTranscurridos': diasTranscurridos,
        'fase': fase,
        'color': color.value
      };

  factory PlantaSecado.fromJson(Map<String, dynamic> json) => PlantaSecado(
      nombre: json['nombre']?.toString() ?? 'Sin nombre',
      fechaInicio:
          DateTime.tryParse(json['fechaInicio']?.toString() ?? '') ?? DateTime.now(),
      diasTranscurridos: json['diasTranscurridos'] ?? 0,
      fase: json['fase'] ?? "Secado",
      color: Planta._parseColor(json['color']));

  double progreso() {
    int totalDias = 14;
    return diasTranscurridos / totalDias;
  }

  void avanzarDia() {
    diasTranscurridos++;
    if (diasTranscurridos >= 14) {
      if (fase == "Secado") {
        fase = "Curado";
        diasTranscurridos = 0;
      } else {
        diasTranscurridos = 14;
      }
    }
  }
}

// Página principal
class HomePage extends StatefulWidget {
  @override
  _HomePageState createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Planta?> plantasArmario = [null, null, null];
  List<Color?> coloresBotonesArmario = [null, null, null];
  List<Planta?> plantasExtra = [];
  List<PlantaSecado?> plantasSecado = [];

  double humedadActual = 50;
  double temperaturaActual = 24;
  int paginaActual = 0;
  Timer? _timer;

  TimeOfDay? horaInicio;
  TimeOfDay? horaFin;
  bool ventiladoresBloqueados = false;

  @override
  void initState() {
    super.initState();
    cargarPlantas();
    cargarSecado();
    _timer = Timer.periodic(Duration(seconds: 1), (_) => _actualizarDatosESP32());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _actualizarDatosESP32() async {
    try {
      final response = await http.get(Uri.parse('http://192.168.0.204/data'));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        setState(() {
          temperaturaActual = data['temperature']?.toDouble() ?? temperaturaActual;
          humedadActual = data['humidity']?.toDouble() ?? humedadActual;
        });
      }
    } catch (e) {
      print('Error leyendo ESP32: $e');
    }
  }

  // ✅ NUEVO: mandar el horario de ventiladores al ESP32 (endpoint /fans)
  Future<void> enviarHorarioVentiladores() async {
    if (horaInicio == null || horaFin == null) {
      print("No envio: falta horaInicio o horaFin");
      return;
    }

    String hhmm(TimeOfDay t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

    final body = {
      "start": hhmm(horaInicio!),
      "end": hhmm(horaFin!),
      "locked": ventiladoresBloqueados,
    };

    try {
      final resp = await http.post(
        Uri.parse('http://192.168.0.204/fans'),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode(body),
      );

      print("POST /fans status=${resp.statusCode} body=${resp.body}");
    } catch (e) {
      print("Error enviando horario: $e");
    }
  }

  Future<void> cargarPlantas() async {
    final prefs = await SharedPreferences.getInstance();
    List<String>? listaJson = prefs.getStringList('plantasArmario');
    if (listaJson != null) {
      setState(() {
        plantasArmario = listaJson.map((e) {
          if (e.isEmpty) return null;
          try {
            return Planta.fromJson(jsonDecode(e));
          } catch (error) {
            print('Planta de armario corrupta ignorada: $error');
            return null;
          }
        }).toList();
        while (plantasArmario.length < 3) plantasArmario.add(null);
      });
    }
    List<String>? listaExtra = prefs.getStringList('plantasExtra');
    if (listaExtra != null) {
      setState(() => plantasExtra = listaExtra.map((e) {
            if (e.isEmpty) return null;
            try {
              return Planta.fromJson(jsonDecode(e));
            } catch (error) {
              print('Planta extra corrupta ignorada: $error');
              return null;
            }
          }).toList());
    }
  }

  Future<void> guardarPlantas() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('plantasArmario',
        plantasArmario.map((e) => e != null ? jsonEncode(e.toJson()) : '').toList());
    await prefs.setStringList('plantasExtra',
        plantasExtra.map((e) => e != null ? jsonEncode(e.toJson()) : '').toList());
  }

  Future<void> cargarSecado() async {
    final prefs = await SharedPreferences.getInstance();
    List<String>? lista = prefs.getStringList('plantasSecado');
    if (lista != null) {
      setState(() => plantasSecado = lista.map((e) {
            if (e.isEmpty) return null;
            try {
              return PlantaSecado.fromJson(jsonDecode(e));
            } catch (error) {
              print('Planta de secado corrupta ignorada: $error');
              return null;
            }
          }).toList());
    }
  }

  Future<void> guardarSecado() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('plantasSecado',
        plantasSecado.map((e) => e != null ? jsonEncode(e.toJson()) : '').toList());
  }

  void enviarHumedadAlESP32Armario() {
    List<Planta> validas = plantasArmario.where((p) => p != null).map((p) => p!).toList();
    if (validas.isEmpty) return;
    int humedad = validas.map((p) => p.humedadActual()).reduce((a, b) => a < b ? a : b);
    print("Enviando humedad mínima $humedad% al ESP32 según plantas del armario");
  }

  Future<void> mostrarFormulario({
    int? index,
    Planta? planta,
    bool esArmario = true,
    Color? colorInicial,
    Function(Color)? onColorSeleccionado,
  }) async {
    final nombreController = TextEditingController(text: planta?.nombre ?? '');
    DateTime fechaPlantacion = planta?.fechaPlantacion ?? DateTime.now();
    String vida = planta?.vida ?? 'muy_rapida_8_9';
    Color colorPlanta = planta?.color ?? colorInicial ?? Colors.green;

    await showDialog(
        context: context,
        builder: (context) => StatefulBuilder(
                builder: (context, setDialogState) => AlertDialog(
                      title: Text(planta != null ? 'Editar Planta' : 'Agregar Planta'),
                      content: SingleChildScrollView(
                        child: Column(
                          children: [
                            TextField(
                              controller: nombreController,
                              decoration: InputDecoration(labelText: 'Nombre de la planta'),
                            ),
                            SizedBox(height: 10),
                            Row(
                              children: [
                                Text(
                                    'Fecha plantación: ${DateFormat('yyyy-MM-dd').format(fechaPlantacion)}'),
                                IconButton(
                                  icon: Icon(Icons.calendar_today),
                                  onPressed: () async {
                                    DateTime? picked = await showDatePicker(
                                      context: context,
                                      initialDate: fechaPlantacion,
                                      firstDate: DateTime(2000),
                                      lastDate: DateTime(2100),
                                    );
                                    if (picked != null) setDialogState(() => fechaPlantacion = picked);
                                  },
                                )
                              ],
                            ),
                            SizedBox(height: 10),
                            Row(
                              children: [
                                Text('Color: '),
                                GestureDetector(
                                  onTap: () {
                                    showDialog(
                                      context: context,
                                      builder: (_) => AlertDialog(
                                        title: Text('Seleccionar color'),
                                        content: BlockPicker(
                                          pickerColor: colorPlanta,
                                          onColorChanged: (color) {
                                            setDialogState(() => colorPlanta = color);
                                            if (onColorSeleccionado != null) onColorSeleccionado(color);
                                          },
                                        ),
                                        actions: [
                                          TextButton(
                                              onPressed: () => Navigator.pop(context), child: Text('OK'))
                                        ],
                                      ),
                                    );
                                  },
                                  child: Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                        color: colorPlanta, border: Border.all(color: Colors.black)),
                                  ),
                                )
                              ],
                            ),
                            SizedBox(height: 10),
                            DropdownButton<String>(
                              value: vida,
                              onChanged: (v) {
                                if (v != null) setDialogState(() => vida = v);
                              },
                              items: [
                                DropdownMenuItem(child: Text('8-9 semanas'), value: 'muy_rapida_8_9'),
                                DropdownMenuItem(child: Text('9-10 semanas'), value: 'rapida_9_10'),
                                DropdownMenuItem(child: Text('10-11 semanas'), value: 'estandar_10_11'),
                                DropdownMenuItem(child: Text('11-12 semanas'), value: 'lenta_11_12'),
                              ],
                            )
                          ],
                        ),
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancelar')),
                        TextButton(
                            onPressed: () {
                              if (nombreController.text.isEmpty) return;
                              Planta nueva = Planta(
                                  nombre: nombreController.text,
                                  fechaPlantacion: fechaPlantacion,
                                  vida: vida,
                                  color: colorPlanta);
                              setState(() {
                                if (esArmario) {
                                  plantasArmario[index!] = nueva;
                                  coloresBotonesArmario[index] = colorPlanta; // Actualiza botón
                                  enviarHumedadAlESP32Armario();
                                } else {
                                  if (index != null && index < plantasExtra.length) {
                                    plantasExtra[index] = nueva;
                                  } else {
                                    plantasExtra.add(nueva);
                                  }
                                }
                              });
                              guardarPlantas();
                              Navigator.pop(context);
                            },
                            child: Text('Guardar'))
                      ],
                    )));
  }

  Future<void> confirmarEliminar(int index, bool esArmario) async {
    bool confirm1 = await showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Confirmar eliminación'),
        content: Text('¿Eliminar planta?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text('Eliminar'))
        ],
      ),
    );
    if (confirm1) {
      bool confirm2 = await showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('Segunda confirmación'),
          content: Text('¿Estás seguro?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text('Eliminar'))
          ],
        ),
      );
      if (confirm2) {
        setState(() {
          if (esArmario) {
            plantasArmario[index] = null;
            enviarHumedadAlESP32Armario();
          } else {
            plantasExtra.removeAt(index);
          }
        });
        guardarPlantas();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Gestor de Plantas')),
      body: paginaActual == 0
          ? pantallaPlantas()
          : paginaActual == 1
              ? pantallaVentiladores()
              : pantallaSecado(),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: paginaActual,
        onTap: (i) => setState(() => paginaActual = i),
        items: [
          BottomNavigationBarItem(icon: Icon(Icons.local_florist), label: 'Plantas'),
          BottomNavigationBarItem(icon: Icon(Icons.air), label: 'Ventiladores'),
          BottomNavigationBarItem(icon: Icon(Icons.sunny), label: 'Secado'),
        ],
      ),
    );
  }

  // --- Pantalla plantas ---
  Widget pantallaPlantas() {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              gauge('Humedad', humedadActual),
              gauge('Temperatura', temperaturaActual),
            ],
          ),
          SizedBox(height: 20),
          Expanded(
            child: ListView(children: [
              ...List.generate(plantasArmario.length, (index) {
                final planta = plantasArmario[index];
                return tarjetaPlanta(planta, index, true);
              }),
              ...List.generate(plantasExtra.length, (index) {
                final planta = plantasExtra[index];
                return tarjetaPlanta(planta, index, false);
              }),
              ListTile(
                leading: Icon(Icons.add, color: Colors.green),
                title: Text('Agregar planta extra'),
                onTap: () => mostrarFormulario(esArmario: false),
              )
            ]),
          )
        ],
      ),
    );
  }

  Widget tarjetaPlanta(Planta? planta, int index, bool esArmario) {
    final perfil = planta?.perfilVida;
    final totalSemanas = perfil?.length ?? 0;

    return Card(
      child: ListTile(
        title: Text(planta?.nombre ?? (esArmario ? 'Agregar Planta' : 'Planta extra')),
        subtitle: planta != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Semana ${planta.semanaActual()} / $totalSemanas'),
                  LinearProgressIndicator(
                      value: planta.progresoVida(),
                      color: planta.color,
                      backgroundColor: planta.color.withOpacity(0.3)),
                  if (esArmario)
                    Text(
                        'Humedad actual/objetivo: ${humedadActual.toInt()}% / ${plantasArmario.where((p) => p != null).map((p) => p!.humedadActual()).reduce((a, b) => a < b ? a : b)}%'),
                  if (!esArmario) Text('Tiempo restante: ${totalSemanas - planta.semanaActual()} semanas'),
                ],
              )
            : null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (planta != null) ...[
              IconButton(
                  icon: Icon(Icons.edit),
                  onPressed: () => mostrarFormulario(index: index, planta: planta, esArmario: esArmario)),
              IconButton(icon: Icon(Icons.delete), onPressed: () => confirmarEliminar(index, esArmario)),
              if (esArmario && planta.semanaActual() >= totalSemanas - 1)
                IconButton(
                  icon: Icon(Icons.check, color: Colors.orange),
                  tooltip: 'Cosechar',
                  onPressed: () {
                    setState(() {
                      plantasSecado.add(PlantaSecado(nombre: planta.nombre, fechaInicio: DateTime.now(), color: planta.color));
                      plantasArmario[index] = null;
                      enviarHumedadAlESP32Armario();
                      guardarPlantas();
                      guardarSecado();
                    });
                  },
                ),
            ],
            if (planta == null)
              IconButton(
                icon: Icon(Icons.add),
                color: esArmario ? coloresBotonesArmario[index] ?? Colors.grey[800] : Colors.green,
                onPressed: () async {
                  Color colorSeleccionado = esArmario ? (coloresBotonesArmario[index] ?? Colors.green) : Colors.green;
                  await mostrarFormulario(
                      index: esArmario ? index : null,
                      esArmario: esArmario,
                      colorInicial: colorSeleccionado,
                      onColorSeleccionado: (color) {
                        setState(() {
                          if (esArmario) coloresBotonesArmario[index] = color;
                        });
                      });
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget gauge(String label, double value) {
    return Column(
      children: [
        Text(label),
        SizedBox(height: 5),
        Stack(
          alignment: Alignment.center,
          children: [
            Container(width: 60, height: 60, child: CircularProgressIndicator(value: value / 100, strokeWidth: 8)),
            Text('${value.toInt()}%'),
          ],
        )
      ],
    );
  }

  // --- Ventiladores ---
  Widget pantallaVentiladores() {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        children: [
          Text('Configurar horario ventiladores', style: TextStyle(fontSize: 18)),
          SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              ElevatedButton(
                  onPressed: ventiladoresBloqueados
                      ? null
                      : () async {
                          TimeOfDay? picked =
                              await showTimePicker(context: context, initialTime: TimeOfDay.now());
                          if (picked != null) setState(() => horaInicio = picked);
                        },
                  child: Text('Hora inicio: ${horaInicio != null ? horaInicio!.format(context) : "--:--"}')),
              ElevatedButton(
                  onPressed: ventiladoresBloqueados
                      ? null
                      : () async {
                          TimeOfDay? picked =
                              await showTimePicker(context: context, initialTime: TimeOfDay.now());
                          if (picked != null) setState(() => horaFin = picked);
                        },
                  child: Text('Hora fin: ${horaFin != null ? horaFin!.format(context) : "--:--"}')),
            ],
          ),
          SizedBox(height: 20),
          ElevatedButton(
              onPressed: () async {
                setState(() => ventiladoresBloqueados = !ventiladoresBloqueados);
                await enviarHorarioVentiladores(); // ✅ AQUÍ el cambio bueno
              },
              child: Text(ventiladoresBloqueados ? 'Editar' : 'Confirmar'))
        ],
      ),
    );
  }

  // --- Secado ---
  Widget pantallaSecado() {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: Column(
        children: [
          Text('Plantas en Secado/Curado', style: TextStyle(fontSize: 18)),
          SizedBox(height: 10),
          ElevatedButton.icon(
            icon: Icon(Icons.add),
            label: Text('Agregar planta manual'),
            onPressed: () async {
              final nombreController = TextEditingController();
              Color colorSeleccionado = Colors.green;
              DateTime fechaInicio = DateTime.now();
              String faseSeleccionada = "Secado";

              await showDialog(
                  context: context,
                  builder: (_) => AlertDialog(
                        title: Text('Agregar planta a secado'),
                        content: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextField(controller: nombreController, decoration: InputDecoration(labelText: 'Nombre')),
                            SizedBox(height: 10),
                            Row(
                              children: [
                                Text('Fecha inicio: ${DateFormat('yyyy-MM-dd').format(fechaInicio)}'),
                                IconButton(
                                  icon: Icon(Icons.calendar_today),
                                  onPressed: () async {
                                    DateTime? picked = await showDatePicker(
                                      context: context,
                                      initialDate: fechaInicio,
                                      firstDate: DateTime(2000),
                                      lastDate: DateTime(2100),
                                    );
                                    if (picked != null) setState(() => fechaInicio = picked);
                                  },
                                )
                              ],
                            ),
                            SizedBox(height: 10),
                            Row(
                              children: [
                                Text('Color: '),
                                GestureDetector(
                                  onTap: () {
                                    showDialog(
                                        context: context,
                                        builder: (_) => AlertDialog(
                                              title: Text('Seleccionar color'),
                                              content: BlockPicker(
                                                pickerColor: colorSeleccionado,
                                                onColorChanged: (color) => setState(() => colorSeleccionado = color),
                                              ),
                                              actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text('OK'))],
                                            ));
                                  },
                                  child: Container(
                                      width: 24,
                                      height: 24,
                                      decoration: BoxDecoration(color: colorSeleccionado, border: Border.all(color: Colors.black))),
                                ),
                              ],
                            ),
                          ],
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancelar')),
                          TextButton(
                              onPressed: () {
                                if (nombreController.text.isEmpty) return;
                                setState(() {
                                  plantasSecado.add(PlantaSecado(
                                      nombre: nombreController.text,
                                      fechaInicio: fechaInicio,
                                      color: colorSeleccionado,
                                      fase: faseSeleccionada));
                                  guardarSecado();
                                });
                                Navigator.pop(context);
                              },
                              child: Text('Agregar')),
                        ],
                      ));
            },
          ),
          SizedBox(height: 10),
          Expanded(
            child: ListView.builder(
                itemCount: plantasSecado.length,
                itemBuilder: (context, index) {
                  final p = plantasSecado[index];
                  if (p == null) return SizedBox();
                  return Card(
                    child: ListTile(
                      title: Text(p.nombre),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Fase: ${p.fase}'),
                          LinearProgressIndicator(value: p.progreso(), color: p.color, backgroundColor: p.color.withOpacity(0.3)),
                        ],
                      ),
                      trailing: IconButton(
                        icon: Icon(Icons.arrow_upward, color: Colors.blue),
                        tooltip: 'Avanzar día',
                        onPressed: () {
                          setState(() {
                            p.avanzarDia();
                            guardarSecado();
                          });
                        },
                      ),
                    ),
                  );
                }),
          )
        ],
      ),
    );
  }
}
