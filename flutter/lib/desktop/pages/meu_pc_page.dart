import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

/// Cor da parede. A barra da janela usa a mesma cor.
const kMeuPcParede = Color(0xFF12262B);

const _kFaixa = Color(0xFF0E1719);
const _kClaro = Color(0xFFF2F0EA);
const _kOpcaoId = 'meu-pc-id';
const _kCodigoFonte = 'https://github.com/oCesaum/rustdesk/tree/meu-pc';

enum _Estado {
  semId,
  semConta,
  verificando,
  ligado,
  semResposta,
  semConexao
}

/// Tela inicial do Meu PC: um único computador, conectado em 1 clique.
class MeuPcPage extends StatefulWidget {
  const MeuPcPage({Key? key}) : super(key: key);

  @override
  State<MeuPcPage> createState() => _MeuPcPageState();
}

class _MeuPcPageState extends State<MeuPcPage> with WindowListener {
  static const _evento = 'callback_query_onlines';
  static const _ouvinte = 'MeuPcPage';
  static final _formatoId = RegExp(r'^[A-Za-z0-9_-]{6,}$');
  static const _intervalo = Duration(seconds: 10);
  // Sem resposta do servidor por 2 consultas, a 3ª já mostra "Sem conexão".
  static const _validade = Duration(seconds: 25);

  String _id = '';
  // ID do RustDesk oficial instalado neste computador, se houver.
  String _idLocal = '';
  // Vazio: usa o servidor público, que pede a entrada com uma conta.
  String _servidor = '';
  _Estado _estado = _Estado.semId;
  Timer? _timer;
  StreamSubscription? _conta;
  DateTime _ultimaResposta = DateTime.now();
  bool _minimizada = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    platformFFI.registerEventHandler(_evento, _ouvinte, _aoResponder);
    _id = bind.mainGetLocalOption(key: _kOpcaoId);
    final servidor = ServerConfig.fromOptions(
            jsonDecode(bind.mainGetOptionsSync()) as Map<String, dynamic>)
        .encode();
    if (_lerServidor(servidor) != null) _servidor = servidor;
    _estado = _estadoInicial;
    // O nome fica vazio quando ninguém entrou ou quando a entrada venceu.
    _conta = gFFI.userModel.userName.listen((_) => _recomecar());
    _lerIdLocal();
    _consultar();
    _timer = Timer.periodic(_intervalo, (_) => _consultar());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _conta?.cancel();
    platformFFI.unregisterEventHandler(_evento, _ouvinte);
    windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _lerIdLocal() async {
    try {
      final programas = Platform.environment['ProgramFiles'];
      final saida = await Process.run(
          '$programas\\RustDesk\\rustdesk.exe', ['--get-id']);
      final id = saida.stdout.toString().trim();
      if (!mounted || !_formatoId.hasMatch(id)) return;
      setState(() => _idLocal = id);
    } on ProcessException {
      // O RustDesk oficial não está instalado aqui.
    }
  }

  _Estado get _estadoInicial => _id.isEmpty
      ? _Estado.semId
      : _servidor.isNotEmpty || gFFI.userModel.isLogin
          ? _Estado.verificando
          : _Estado.semConta;

  void _consultar() {
    if (_estadoInicial != _Estado.verificando) return;
    if (_estado != _Estado.semConexao &&
        DateTime.now().difference(_ultimaResposta) > _validade) {
      setState(() => _estado = _Estado.semConexao);
    }
    bind.queryOnlines(ids: [_id]);
  }

  Future<void> _aoResponder(Map<String, dynamic> evt) async {
    if (!mounted || _estadoInicial != _Estado.verificando) return;
    bool contem(dynamic ids) => ids is String && ids.split(',').contains(_id);
    final _Estado novo;
    if (contem(evt['onlines'])) {
      novo = _Estado.ligado;
    } else if (contem(evt['offlines'])) {
      novo = _Estado.semResposta;
    } else {
      return;
    }
    _ultimaResposta = DateTime.now();
    if (novo != _estado) setState(() => _estado = novo);
  }

  void _recomecar() {
    if (!mounted) return;
    setState(() {
      _estado = _estadoInicial;
      _ultimaResposta = DateTime.now();
    });
    _consultar();
  }

  /// Lê o código que o RustDesk do PC exporta. Devolve null se faltar o
  /// endereço ou se a chave não tiver 32 bytes: sem a chave certa, a conexão
  /// não fica criptografada.
  ServerConfig? _lerServidor(String codigo) {
    try {
      final config = ServerConfig.decode(codigo);
      if (config.idServer.trim().isEmpty) return null;
      return base64Decode(config.key.trim()).length == 32 ? config : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _salvar(String id, ServerConfig? servidor) async {
    await bind.mainSetLocalOption(key: _kOpcaoId, value: id);
    await setServerConfig(null, null, servidor ?? ServerConfig());
    _id = id;
    _servidor = servidor?.encode() ?? '';
    _recomecar();
  }

  void _abrirConfiguracoes() {
    final controller = TextEditingController(text: _id);
    final controllerServidor = TextEditingController(text: _servidor);
    String? erro;
    String? erroServidor;
    gFFI.dialogManager.show((setState, close, context) {
      void salvar() {
        final id = controller.text.replaceAll(' ', '');
        final codigo = controllerServidor.text.trim();
        final servidor = _lerServidor(codigo);
        setState(() {
          erro = !_formatoId.hasMatch(id)
              ? 'Digite o ID que aparece no RustDesk do seu PC.'
              : id == _idLocal
                  ? 'Este é o ID deste computador. Digite o ID do outro.'
                  : null;
          erroServidor = codigo.isEmpty || servidor != null
              ? null
              : 'Este código não é válido. Copie o código de novo no seu PC.';
        });
        if (erro != null || erroServidor != null) return;
        close();
        _salvar(id, servidor);
      }

      return CustomAlertDialog(
        title: const Text('Configurações'),
        contentBoxConstraints: const BoxConstraints.tightFor(width: 440),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_idLocal.isNotEmpty)
              SelectableText(_textoIdLocal).marginOnly(bottom: 20),
            TextField(
              controller: controller,
              autofocus: true,
              decoration:
                  InputDecoration(labelText: 'ID do seu PC', errorText: erro),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controllerServidor,
              decoration: InputDecoration(
                labelText: 'Código do servidor (opcional)',
                helperText: 'Deixe vazio para usar o servidor público, com a '
                    'sua conta Google.',
                helperMaxLines: 2,
                errorText: erroServidor,
                errorMaxLines: 2,
              ),
            ),
            const SizedBox(height: 16),
            TextButton(
              style: _estiloLink,
              onPressed: () {
                close();
                DesktopTabPage.onAddSetting();
              },
              child: const Text('Configurações avançadas'),
            ),
            const SizedBox(height: 16),
            const Text(
              'O Meu PC é uma versão modificada do RustDesk, com licença AGPL-3.0.',
              style: TextStyle(fontSize: 13),
            ),
            TextButton(
              style: _estiloLink,
              onPressed: () => launchUrl(Uri.parse(_kCodigoFonte)),
              child: const Text('Ver o código-fonte'),
            ),
          ],
        ),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: salvar),
        ],
        onSubmit: salvar,
        onCancel: close,
      );
    });
  }

  String get _textoIdLocal => 'ID deste computador: ${formatID(_idLocal)}';

  String get _textoEstado {
    switch (_estado) {
      case _Estado.semId:
        return 'Informe o seu PC';
      case _Estado.semConta:
        return 'Entre na sua conta';
      case _Estado.verificando:
        return 'Verificando';
      case _Estado.ligado:
        return 'PC ligado';
      case _Estado.semResposta:
        return 'PC sem resposta';
      case _Estado.semConexao:
        return 'Sem conexão';
    }
  }

  // Sem recuo lateral, para alinhar com os campos.
  static final _estiloLink = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(vertical: 8),
      shape: const RoundedRectangleBorder());

  ButtonStyle _estilo(
      {required Color texto, Color? fundo, required double tamanho}) {
    return ButtonStyle(
      foregroundColor: MaterialStatePropertyAll(texto),
      backgroundColor: MaterialStatePropertyAll(fundo ?? Colors.transparent),
      overlayColor: MaterialStatePropertyAll(texto.withOpacity(0.10)),
      elevation: const MaterialStatePropertyAll(0),
      visualDensity: VisualDensity.standard,
      minimumSize: const MaterialStatePropertyAll(Size(0, 50)),
      padding: MaterialStatePropertyAll(
          EdgeInsets.symmetric(horizontal: fundo == null ? 14 : 28)),
      shape: MaterialStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
      side: MaterialStateProperty.resolveWith((estados) =>
          estados.contains(MaterialState.focused)
              ? const BorderSide(color: Color(0xFFD9A860), width: 2)
              : BorderSide.none),
      textStyle: MaterialStatePropertyAll(TextStyle(
          fontSize: tamanho,
          fontWeight: fundo == null ? FontWeight.w400 : FontWeight.w600)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final semId = _estado == _Estado.semId;
    final semConta = _estado == _Estado.semConta;
    return LayoutBuilder(builder: (context, limites) {
      final escala = _escala(limites.biggest);
      return Stack(children: [
        Positioned.fill(
          child: CustomPaint(painter: _Mesa(_estado == _Estado.ligado)),
        ),
        Positioned(
          left: 36,
          right: 36,
          bottom: 116,
          child: Semantics(
            liveRegion: true,
            child: Text(
              _textoEstado,
              maxLines: 1,
              style: TextStyle(
                fontSize: min(60 * escala, 84.0),
                height: 1.33,
                fontWeight: FontWeight.w300,
                letterSpacing: -1,
                color: _kClaro,
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 92,
          child: Container(
            color: _kFaixa,
            padding: const EdgeInsets.only(left: 36, right: 22),
            child: Row(children: [
              TextButton(
                style: _estilo(texto: _kFaixa, fundo: _kClaro, tamanho: 17),
                onPressed: semId
                    ? _abrirConfiguracoes
                    : semConta
                        ? loginDialog
                        : () => connect(context, _id),
                child: Text(semId
                    ? 'Informar ID do PC'
                    : semConta
                        ? 'Entrar com o Google'
                        : 'Conectar ao meu PC'),
              ),
              if (!semId && !semConta)
                TextButton(
                  style: _estilo(texto: _kClaro, tamanho: 16),
                  onPressed: () => connect(context, _id, isFileTransfer: true),
                  child: const Text('Enviar arquivos'),
                ).marginOnly(left: 16),
              const Spacer(),
              if (semId && _idLocal.isNotEmpty)
                SelectableText(
                  _textoIdLocal,
                  style: const TextStyle(fontSize: 16, color: _kClaro),
                ).marginOnly(right: 14),
              if (!semId)
                TextButton(
                  style: _estilo(texto: const Color(0xFFA9B4B4), tamanho: 14),
                  onPressed: _abrirConfiguracoes,
                  child: const Text('Configurações'),
                ),
            ]),
          ),
        ),
      ]);
    });
  }

  // Comportamento da janela que a tela original do RustDesk tratava.

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      _minimizada = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      // O Windows não redesenha a janela enquanto ela está minimizada.
      if (_minimizada && isWindows) Get.forceAppUpdate();
      _minimizada = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    bind.mainOnMainWindowClose();
  }
}

/// O desenho aprovado tem 960 x 504 abaixo da barra da janela.
double _escala(Size tamanho) => min(tamanho.width / 960, tamanho.height / 504);

/// Mesa com o computador. O monitor só acende quando o PC está ligado.
class _Mesa extends CustomPainter {
  final bool ligado;

  const _Mesa(this.ligado);

  @override
  void paint(Canvas canvas, Size size) {
    final e = _escala(size);
    final chao = size.height - 188 * e;

    void retangulo(double x, double y, double l, double a, int cor) =>
        canvas.drawRect(
            Rect.fromLTWH(x, y, l, a), Paint()..color = Color(cor));
    void poligono(List<double> p, int cor) {
      final pontos = [
        for (var i = 0; i < p.length; i += 2) Offset(p[i], p[i + 1])
      ];
      canvas.drawPath(
          Path()..addPolygon(pontos, true), Paint()..color = Color(cor));
    }

    canvas.drawRect(Offset.zero & size, Paint()..color = kMeuPcParede);
    canvas.drawRect(Rect.fromLTRB(0, chao, size.width, size.height),
        Paint()..color = const Color(0xFF0C191C));

    // Janela da parede, presa à esquerda. As coordenadas são as do desenho,
    // que conta 36 px de barra da janela no alto.
    canvas.save();
    canvas.translate(0, size.height - 540 * e);
    canvas.scale(e);
    retangulo(92, 66, 170, 170, 0xFF0B181C);
    retangulo(100, 74, 73, 154, 0xFF234448);
    retangulo(181, 74, 73, 154, 0xFF234448);
    poligono([
      100, 176, 122, 176, 122, 146, 148, 146, 148, 190, 173, 190, 173, 228, //
      100, 228
    ], 0xFF142C31);
    poligono([
      181, 190, 199, 190, 199, 150, 227, 150, 227, 176, 254, 176, 254, 228, //
      181, 228
    ], 0xFF142C31);
    retangulo(130, 156, 6, 8, 0xFFD9A860);
    retangulo(208, 160, 6, 8, 0xFFD9A860);
    canvas.restore();

    // Computador, preso à direita.
    canvas.save();
    canvas.translate(size.width - 960 * e, size.height - 540 * e);
    canvas.scale(e);
    if (ligado) {
      poligono([462, 352, 798, 352, 880, 448, 380, 448], 0xFF1D3B3E);
    }
    canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(450, 96, 360, 212),
            const Radius.circular(3)),
        Paint()..color = const Color(0xFF060C0E));
    if (ligado) {
      retangulo(457, 103, 346, 198, 0xFF7FB0AE);
      retangulo(457, 103, 346, 27, 0xFF6A9C9B);
      retangulo(480, 150, 176, 126, 0xFFDCE8E2);
      retangulo(676, 150, 104, 80, 0xFFA9CBC6);
    } else {
      retangulo(457, 103, 346, 198, 0xFF0E1D21);
    }
    retangulo(606, 308, 48, 38, 0xFF060C0E);
    retangulo(556, 346, 148, 8, 0xFF060C0E);
    poligono([514, 384, 734, 384, 746, 412, 502, 412], 0xFF070E10);
    poligono([520, 388, 729, 388, 731, 393, 518, 393], 0xFF274448);
    poligono([516, 396, 733, 396, 735, 401, 514, 401], 0xFF274448);
    poligono([512, 404, 737, 404, 738, 408, 510, 408], 0xFF274448);
    canvas.drawOval(
        Rect.fromCenter(center: const Offset(790, 400), width: 30, height: 20),
        Paint()..color = const Color(0xFF070E10));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Mesa antiga) => antiga.ligado != ligado;
}
