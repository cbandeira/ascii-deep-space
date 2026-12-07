# ASCII Deep Space

Protetor de tela para Linux com tema espacial:
um pequeno universo vivo desenhado só com caracteres de texto, com trilha
ambiente gerada por código. De vez em quando um astronauta passa ao
fundo. Há duas cenas:

- **Ringed World:** um planeta gasoso com anéis e luas, na frente de uma
  nebulosa, com estrelas, poeira cósmica, meteoros e cometas.
- **Solar System:** uma estrela no centro e seis planetas, cada um na sua
  órbita, com luas, um cinturão de asteroides e, de vez em quando, um cometa
  com a cauda apontada para longe da estrela.

Nada aqui é vídeo. A cena é simulada e calculada a cada frame numa grade de
caracteres, com buffer de profundidade, iluminação e brilho de fósforo, então
nunca se repete exatamente.

É um fork do [ASCII Reef](https://github.com/a0s/ascii-reef), de a0s (licença
MIT). Do Reef vêm o rasterizador de caracteres com profundidade, a câmera, o
pipeline de brilho, o gerador de música e a base do port para Linux (SDL2,
serviço de ociosidade).

## Requisitos

- Zorin OS 18 / Ubuntu 24.04 ou derivado, sessão GNOME (Wayland ou X11)
- Swift 6 (via [swiftly](https://www.swift.org/install/linux/), escolhendo a plataforma Ubuntu 24.04)
- `sudo apt install libsdl2-dev libsdl2-ttf-dev mpv`

## Instalação

```sh
Linux/install.sh
```

O script compila o programa e instala tudo em `~/.local`:
- o comando `ascii-deep-space`;
- o atalho no menu de aplicativos;
- a música;
- o serviço `ascii-deep-space-idle`, que abre o protetor depois de alguns minutos sem uso.
- o ícone na bandeja `ascii-deep-space-tray`, que inicia com a sessão (veja abaixo).

Para remover tudo: `Linux/uninstall.sh` (suas configurações ficam).

Se o ASCII Reef também estiver instalado, desligue o serviço dele para os dois
não abrirem juntos:

```sh
systemctl --user disable --now ascii-reef-idle.service
```

## Uso

```sh
ascii-deep-space               # tela cheia; qualquer tecla, clique ou movimento fecha
ascii-deep-space --window      # numa janela (Esc ou q fecha)
ascii-deep-space --no-music
ascii-deep-space --scene solar  # uma cena específica (ringed, solar ou random)
ascii-deep-space --text        # um frame como texto puro
ascii-deep-space --frame f.bmp --at 60 --seed 7   # um frame em imagem, aos 60 s
```

Variáveis para testar eventos raros: `ASCII_DEEP_SPACE_ASTRONAUT_NOW=1` (o
astronauta aparece logo) e `ASCII_DEEP_SPACE_EVENTS_NOW=1` (um meteoro e um
cometa nos primeiros segundos).

## Ativação por ociosidade

O GNOME no Wayland não aceita protetores de tela de terceiros. O serviço
`ascii-deep-space-idle` faz esse papel:
- **tempo ocioso:** lê do GNOME, pelo D-Bus (`org.gnome.Mutter.IdleMonitor`), há quanto tempo ninguém mexe no computador;
- **abertura:** abre o protetor depois de `IDLE_MINUTES`, a menos que haja vídeo tocando ou a tela esteja bloqueada;
- **fechamento:** fecha o protetor ao detectar qualquer entrada.

Configuração em `~/.config/ascii-deep-space/idle.conf`:

```sh
IDLE_MINUTES=5          # 0 desliga
#ASCII_DEEP_SPACE_ARGS="--no-music"
```

Logs: `journalctl --user -u ascii-deep-space-idle -f`.

## Ícone na bandeja

O `ascii-deep-space-tray` mostra um ícone na bandeja do painel; no Zorin, à direita da barra de tarefas (precisa de uma extensão de ícones de bandeja no GNOME; no Zorin OS, a zorin-appindicator). Pacote necessário: `sudo apt install gir1.2-ayatanaappindicator3-0.1`.

- **Protetor de tela ligado:** liga ou desliga a ativação por ociosidade. Ao desligar, guarda o tempo atual para a próxima vez.
- **Tempo de inatividade:** minutos sem uso até o protetor abrir.
- **Cena:** Aleatória, Ringed World ou Solar System.
- **Música:** liga ou desliga a trilha.
- **Mostrar agora:** abre o protetor em tela cheia. Espera 1,5 s para o menu fechar antes.
- **Pré-visualizar numa janela:** abre o protetor numa janela.
- **Serviço ativo / parado:** estado do serviço `ascii-deep-space-idle`. Com ele parado, **Iniciar serviço** o liga.

O ícone abre sozinho ao entrar na sessão (atalho em `~/.config/autostart`). Para abrir à mão: `ascii-deep-space-tray`.

## Configurações

`~/.config/ascii-deep-space/settings.json`. Todas as chaves são opcionais:

```json
{
  "music": true, "volume": 0.6, "hud": false, "fps": 30, "charSize": 1.0,
  "scene": "random", "randomScenes": ["ringed", "solar"],
  "ringed": { "moons": 2, "meteors": true, "astronaut": true, "dust": true, "nebula": 1.0 },
  "solar": { "belt": true, "comet": true, "meteors": true, "astronaut": true, "dust": true, "nebula": 0.35 }
}
```

| Chave | Padrão | O que faz |
| --- | --- | --- |
| `music`, `volume` | `true`, `0.6` | trilha ambiente e volume (0–1) |
| `hud` | `false` | linha de status no canto (caracteres, fps) |
| `fps` | `30` | 30 ou 60 quadros por segundo |
| `charSize` | `1.0` | tamanho dos caracteres (0.25–2); menor dá grade mais fina e mais CPU |
| `scene` | `random` | `ringed`, `solar` ou `random` |
| `randomScenes` | todas | entre quais cenas o `random` sorteia |
| `ringed.moons` | `2` | luas (0–3) |
| `ringed.meteors` | `true` | meteoros, estrelas cadentes e cometas |
| `ringed.astronaut` | `true` | um astronauta de vez em quando |
| `ringed.dust` | `true` | poeira cósmica em primeiro plano |
| `ringed.nebula` | `1.0` | brilho da nebulosa (0–2) |
| `solar.belt` | `true` | cinturão de asteroides |
| `solar.comet` | `true` | o cometa em órbita alongada |
| `solar.meteors`, `solar.astronaut`, `solar.dust` | `true` | como no `ringed` |
| `solar.nebula` | `0.35` | brilho da nebulosa (0–2) |

## Como funciona

| Arquivo | O que tem |
| --- | --- |
| `Sources/DeepSpace/Engine/CellBuffer.swift` | a grade de caracteres com buffer de profundidade (do Reef) |
| `Sources/DeepSpace/Engine/Core.swift` | vetores, câmera, ruído, interseção raio-esfera |
| `Sources/DeepSpace/Engine/Space.swift` | paleta, rampas de caracteres, `Layer`, `SpaceScene` (passo fixo, brilho, linha de status) |
| `Sources/DeepSpace/Space/RingedWorld.swift` | a cena Ringed World: câmera, sol, enquadramento e camadas |
| `Sources/DeepSpace/Space/Giant.swift` | o planeta (faixas com rotação diferencial, tempestade, sombra dos anéis) e os anéis (aneletos de partículas em órbita kepleriana, sombra do planeta) |
| `Sources/DeepSpace/Space/Moons.swift` | luas com crateras, fases, eclipses e órbitas pontilhadas |
| `Sources/DeepSpace/Space/Nebula.swift` | a nebulosa violeta e magenta, no infinito, evoluindo devagar |
| `Sources/DeepSpace/Space/Starfield.swift` | estrelas com cintilação independente |
| `Sources/DeepSpace/Space/Dust.swift` | poeira em várias profundidades (paralaxe) |
| `Sources/DeepSpace/Space/Meteors.swift` | estrelas cadentes e cometas |
| `Sources/DeepSpace/Space/Astronaut.swift` | o astronauta, desenhado em caracteres |
| `Sources/DeepSpace/Space/SolarWorld.swift` | a cena Solar System: câmera girando devagar em volta do sistema, enquadramento e camadas |
| `Sources/DeepSpace/Space/Star.swift` | a estrela: granulação, manchas, coroa pontilhada |
| `Sources/DeepSpace/Space/Planets.swift` | os seis planetas, suas luas e as órbitas pontilhadas |
| `Sources/DeepSpace/Space/Belt.swift` | o cinturão de asteroides, em órbitas keplerianas |
| `Sources/DeepSpace/Space/Comet.swift` | o cometa: órbita elíptica, cauda de íons e cauda de poeira |
| `Sources/DeepSpace/App/` | janela SDL2, renderizador (gradiente, brilho, atlas de glifos), configurações, música |
| `Music/generate.swift` | gera a trilha `Resources/ambient.m4a` |

O planeta, os anéis e as luas são traçados por raio em cada célula, ou seja, esferas e
planos analíticos testados contra o buffer de profundidade. Por isso um objeto
passa na frente do outro corretamente. O contrato entre as partes está em
[docs/ENGINE.md](docs/ENGINE.md).

### Nova cena

Para criar uma cena (`Nebula`, `Black Hole`, `Deep Space`,
`Binary Stars`), escreva um `World` com suas camadas, acrescente o caso em
`SpaceKind` e em `SceneChoice` e crie a cena em `SpaceScene.init`.

### Música

```sh
swift build -c release --product space-music
.build/release/space-music /tmp/space.wav
ffmpeg -i /tmp/space.wav -c:a aac -b:a 192k Resources/ambient.m4a
```

O loop tem 240 s, em mi menor, e é periódico, então se repete sem emenda.
Mude a semente ou os acordes no início do arquivo para gerar outra peça.

## Licença

MIT, como o ASCII Reef original: veja [LICENSE](LICENSE).
