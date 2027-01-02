<p align="center">
  <img src="boringNotch/Assets.xcassets/AppIcon.appiconset/notchito-256.png" alt="Ícone do Notchito" width="128">
</p>

<h1 align="center">Notchito</h1>

<p align="center">Transforma o notch do MacBook em caixa de ferramentas para arquivos, companheiro do Claude Code, timer de estudo e central de mídia.</p>

<p align="center"><a href="README.md">English</a> · <b>Português</b></p>

> [!IMPORTANT]
> **O Notchito é um fork do [Boring Notch](https://github.com/TheBoredTeam/boring.notch), do [TheBoredTeam](https://github.com/TheBoredTeam).**
> A maior parte do app é trabalho deles, incluindo o próprio notch, os controles de mídia, o calendário, o espelho, os HUDs e a prateleira de arquivos.
> Este é um projeto pessoal e independente, sem vínculo com eles nem endosso deles.

## O que este fork acrescenta

Mudanças feitas desde dezembro de 2026, a partir do commit [`b7611bb`](https://github.com/TheBoredTeam/boring.notch/commit/b7611bb) do projeto original:

- **Conversão de arquivos ao arrastar e soltar.** Solte arquivos em um formato no notch e o resultado é salvo ao lado do original, sem sobrescrever nada.
  - Imagens (PNG, JPG, HEIC, WEBP, AVIF, TIFF, GIF, BMP, PSD e outras) para PNG, JPG, HEIC, WEBP, TIFF, GIF, BMP ou PDF.
  - Páginas de PDF para qualquer um desses formatos de imagem, ou o texto de um PDF ou de uma imagem para TXT.
- **Ferramentas de arquivo.** Comprima uma imagem, corte em 1080×1350 ou 1080×1920, remova o fundo, junte PDFs e imagens em um só PDF ou copie o texto de uma foto ou de um PDF escaneado. Tudo roda no Mac.
- **Status do Claude Code.** O notch fechado mostra quando uma sessão está trabalhando, precisa da sua aprovação ou terminou, com sons opcionais. Acompanha sessões no Herdr, no terminal ou editor e no app do Claude. Clique no aviso para ir até lá.
- **Luz do Caps Lock.** A luz do teclado interno pisca duas vezes quando o Claude precisa de você e dá uma piscada curta quando terminou e você ainda não viu.
- **Aprovação pelo notch.** O pedido de permissão mostra o comando inteiro, com botões para permitir, negar ou responder no terminal.
- **Timer de estudo.** Contagem regressiva de foco e pausa no notch fechado.
- **Manter acordado.** Impede o Mac de entrar em repouso sozinho por um tempo definido ou até você desligar, com ou sem a tela ligada. Fechar a tampa ainda coloca o Mac em repouso.
- **Monitor do sistema.** Uma aba com processador, memória, rede e bateria, além da bateria dos acessórios Bluetooth que a informam. Clique no processador ou na memória para ver quanto cada programa usa e encerrar algum. Só faz leituras enquanto está aberta.
- **Conta-gotas.** Pegue uma cor de qualquer lugar da tela e o código HEX dela é copiado.
- **Um volume para cada app.** Abaixe ou silencie um app sem mexer nos outros. Precisa do macOS 14.4 e da permissão de Gravação de Áudio do Sistema, que é como o macOS permite isso. Nada é salvo nem enviado.
- **Microfone e saída de som.** Silencie todos os microfones pelo notch ou com um atalho que você escolhe, e defina onde o som toca. O notch fechado mostra quando o microfone está mudo e avisa se o que está em uso não pode ser silenciado, como o de um iPhone.
- **Histórico de copiados.** Vem desativado, fica só na memória e ignora gerenciadores de senha.
- **Uma ilha que muda de tamanho.** Cada página abre no tamanho dela. ⌥⌘M abre a música e ⌥⌘G abre a grade de seções, que mostra a letra de cada uma. Os atalhos podem ser trocados em **Ajustes > Atalhos**.
- **Início.** Cartões pequenos, como relógio, clima, música, próximos eventos, tarefas e apps, em perfis que você organiza.
  O perfil pode trocar por horário ou com um Foco.
- **Agenda e tarefas.** Os calendários e lembretes do Mac, com mês, linha do dia, busca, aviso antes de cada evento e
  botão para entrar na reunião.
- **Clima.** Previsão do Open-Meteo sob um céu desenhado, para uma cidade digitada ou para onde você está. Só um lugar
  aproximado é enviado.
- **Tempo de tela e bem-estar.** Tempo por app, pausas, água, respiração e alongamento. Desligados até você começar, e os
  números ficam no Mac.
- **Apple Saúde.** Um app pequeno de iPhone, em `NotchitoPhone`, envia anéis de atividade, passos, água, sono, batimento em
  repouso e treinos para a página Bem-estar. A água anotada em um aparece no outro. O pareamento é por código, e os dois
  conversam só pela rede local, com criptografia, sem conta nem servidor.
- **Tradução.** No próprio Mac, com os idiomas da Apple (macOS 15 ou mais novo), ou por um servidor que você escolhe, como
  Ollama ou OpenAI.
- **Código.** Revisões, builds e tarefas do GitHub, GitLab, Bitbucket e Jira, com tokens seus guardados nas Chaves.
- **Janelas próprias.** Agenda, tarefas, notas, tradução e letra podem sair do notch e ficar em uma janela de vidro.
- **Central de funções.** Mais de 70 funções adaptadas do Vorssaint, quase todas desligadas até você ligar. Função desligada não é carregada, e as permissões só são pedidas quando você liga algo que precisa delas.
  - Janelas e Dock: alternador de janelas, encaixe nas bordas, prévias no Dock, ordem fixa dos Espaços e proteção contra ⌘Q sem querer.
  - Mouse e teclado: rolagem, botões, gestos, textos prontos e tecla super.
  - Arquivos e busca: barra de comando, painel rápido, menu radial, links limpos, instalador de DMG e "Novo arquivo" no Finder.
  - Captura e mídia: captura com anotações, texto e QR da tela, gravação com editor e conversão de mídia.
  - Manutenção: limpeza, desinstalador, atualizações de apps, Homebrew, portas, brilho de monitores e alertas do sistema.
  - Ilha: notificações, downloads, letras, fila da música, notas e outros agentes de IA.
- **Painel na barra de menu.** Clique no ícone para ver as leituras e os botões das funções ligadas.
- **Identidade própria.** Nome, ícone e identificador do app novos. O atualizador automático do projeto original está desativado.

### Como funciona a integração com o Claude Code

O Claude Code mantém um arquivo pequeno para cada sessão aberta em `~/.claude/sessions`, com o estado e sem a conversa. O app só lê esses arquivos, então o status e a luz não precisam de configuração. O formato não é documentado: uma versão futura do Claude Code pode mudá-lo. No app do Claude, só as sessões de Código têm esse arquivo.

Para responder permissões pelo notch, aí sim é preciso configurar. Os [hooks do Claude Code](https://code.claude.com/docs/en/hooks) enviam eventos para um pequeno servidor HTTP dentro do app. Ele só aceita conexões deste Mac (`127.0.0.1`) e exige um token aleatório, criado na primeira abertura.

Em um pedido de permissão, o hook espera até um minuto por um clique no notch. Sem clique, ou com o app fechado, o Claude Code pergunta no terminal, como sempre. Pedidos longos demais para aparecer inteiros não podem ser permitidos pelo notch, e caracteres ocultos ficam visíveis.

Para configurar, abra **Ajustes > Claude**, copie a configuração dos hooks e junte com o seu `~/.claude/settings.json`. Essa configuração contém o seu token, então não a publique.

## Limitações conhecidas

- Imagens animadas são convertidas em um único quadro.
- Os resultados em WEBP e PDF não mantêm metadados da foto, como data e câmera.
- PDFs protegidos por senha não são aceitos.
- O histórico de copiados não reconhece uma senha copiada de uma página da web.
- O volume do Zoom, do Teams, do Discord e de apps de produção musical não pode ser mudado, para não atrapalhar o compartilhamento de tela e o tempo do áudio neles.
- O mudo age nos controles do microfone. A Siri e alguns apps de chamada podem contornar esses controles, então confira na chamada se você está mudo.
- Dois apps mudando o volume do mesmo app, como o Notchito e o Vorssaint, fazem o som dele tocar duas vezes.
- O mesmo vale para as outras funções: se o Vorssaint e o Notchito usarem a mesma tecla ou o mesmo gesto, os dois respondem. Desligue a função em um deles.
- Os links temporários de captura e o controle de ventoinhas do Vorssaint não foram trazidos.
- Ir para o terminal traz o app para a frente, não a janela ou aba exata.

## Como compilar

Requer macOS 14 ou posterior para rodar e uma versão recente do Xcode para compilar.

1. Clone este repositório.
2. Abra `boringNotch.xcodeproj` e rode o scheme `boringNotch`.

O projeto e as pastas do código mantêm os nomes originais para que as mudanças do projeto original ainda possam ser incorporadas.

Sem um certificado de desenvolvedor da Apple, um build Release só abre com o Hardened Runtime desativado:

```bash
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release \
  CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO build
```

### O app de iPhone

1. Crie `NotchitoPhone/Team.xcconfig` com a linha `DEVELOPMENT_TEAM = ` e a sua equipe da Apple. A conta gratuita serve,
   mas o iOS pede para instalar o app de novo a cada 7 dias.
2. Abra `NotchitoPhone/NotchitoPhone.xcodeproj`, escolha o seu iPhone e aperte Run. Precisa do iOS 17 ou mais novo.
3. No Mac, abra Ajustes → Painéis → Parear um iPhone e leia o código com o iPhone.

## Créditos e licença

- O [Boring Notch](https://github.com/TheBoredTeam/boring.notch), do TheBoredTeam e de quem contribuiu com ele, é a base deste app.
- O [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) e o [NotchDrop](https://github.com/Lakr233/NotchDrop) são usados pelo projeto original.
- A [libwebp](https://chromium.googlesource.com/webm/libwebp), do Google, grava os arquivos WEBP.
- O [Vorssaint](https://github.com/vorssaint/vorssaint-utils), sob a GPL-3.0-or-later, é a origem das pastas `Toolkit` e `FinderNewFile` e de parte do código de áudio do volume por app. O Notchito não tem vínculo com ele.
- O [cgif](https://github.com/dloebl/cgif) grava os GIFs, e os documentos em branco do "Novo arquivo" são do [MenuWish](https://github.com/Goonwb/MenuWish).

Veja os avisos completos em [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES).

Assim como o original, o Notchito é distribuído sob a [GNU General Public License v3.0](LICENSE).
