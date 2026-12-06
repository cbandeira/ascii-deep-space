# ASCII Reef no Linux

Port do protetor de tela de macOS para Linux, com GNOME no Wayland em mente. O código de simulação é o mesmo, compilado sem alterações. A janela e a entrada usam SDL2.

## Requisitos

- Swift 6 via [swiftly](https://www.swift.org/install/linux/)
- Bibliotecas de desenvolvimento do SDL2:
  ```
  sudo apt install libsdl2-dev libsdl2-ttf-dev
  ```
- `mpv` para a música (`sudo apt install mpv`)
- `gdbus` para o lançador por inatividade (vem com `libglib2.0-bin`)

## Instalação

```
Linux/install.sh
```

O script compila o projeto com `swift build -c release --static-swift-stdlib` e instala tudo em `~/.local/`:

- `~/.local/bin/ascii-reef` e `~/.local/bin/ascii-reef-idle`
- `~/.local/share/ascii-reef/` (música e ícone)
- atalho em `~/.local/share/applications/ascii-reef.desktop`
- serviço de usuário `ascii-reef-idle.service`, já habilitado

Ele nunca sobrescreve `idle.conf` nem `settings.json`.

## Uso

```
ascii-reef                  # tela cheia
ascii-reef --window         # em janela, para ver como está
ascii-reef --scene reef     # reef | aquarium | forest | random
ascii-reef --no-music       # sem música
```

Outras opções: `--text` e `--frame FILE.bmp`.

O programa sai sozinho com qualquer tecla, clique ou movimento do mouse, e também ao receber SIGTERM.

## Lançador por inatividade

O GNOME no Wayland não tem uma API para protetor de tela de terceiros, então o `ascii-reef-idle` faz o trabalho:

- Lê o tempo ocioso pelo `org.gnome.Mutter.IdleMonitor` via D-Bus e verifica a cada 5 segundos.
- Quando o tempo passa de `IDLE_MINUTES`, inicia o `ascii-reef`. Ele respeita inibidores de ociosidade (por exemplo, um vídeo tocando) e não inicia com a tela bloqueada.
- Ao detectar entrada do usuário ou bloqueio da tela, encerra o `ascii-reef`.
- Depois que o protetor encerra, só volta a iniciar quando você mexer no computador de novo. Assim, um erro não faz um ciclo de reinício.

Configuração em `~/.config/ascii-reef/idle.conf` (sintaxe de shell):

```
IDLE_MINUTES=5                    # 0 desativa o lançador
#ASCII_REEF_ARGS="--no-music"    # argumentos extras para o ascii-reef
```

Logs:

```
journalctl --user -u ascii-reef-idle -f
```

## settings.json

Arquivo opcional em `~/.config/ascii-reef/settings.json`. Todas as chaves são opcionais. Chave ausente usa o padrão.

| Chave | Padrão | Descrição |
|---|---|---|
| `music` | `true` | Toca a música ambiente |
| `volume` | `0.6` | Volume da música |
| `hud` | `true` | Linha de status no canto superior esquerdo |
| `scene` | `random` | `reef`, `aquarium`, `forest` ou `random` |
| `randomScenes` | `["reef", "aquarium", "forest"]` | entre quais cenas o `random` sorteia; ex.: `["reef", "aquarium"]` deixa a floresta de fora |
| `charSize` | `1.0` | Tamanho do caractere, de 0.25 a 2. Menor = grade mais fina e mais CPU |
| `fps` | `30` | `30` ou `60` |

Por cena, em `reef`, `aquarium` e `forest`:

| Cena | Padrão |
|---|---|
| `reef` | peixe, caranguejo e água-viva ligados |
| `aquarium` | caranguejo ligado, peixe e água-viva desligados |
| `forest` | água-viva ligada com 3 (`jellyCount`), sem caranguejo nem peixe |

Outras chaves por cena: `fishCount`, `crabCount`, `jellyCount` (1 a 5); `lowest` (0 a 1, até onde o peixe nada); `outline` (contorno nas pernas do caranguejo); `fishSize`, `crabSize`, `jellySize`; `tentacles`, `arms`, `weight`; variações entre indivíduos (`*Spread`, de 0 a 0.5); `hidden` (lista de itens ocultos: `anemone` e `fans` no reef, `stones`, `grass` e `clam` no aquário, `kelp` na floresta).

Exemplo:

```json
{"music": true, "volume": 0.6, "hud": true, "scene": "random", "charSize": 1.0, "fps": 30,
 "reef": {"fish": true, "crab": true, "jelly": true},
 "aquarium": {"fish": false, "crab": true},
 "forest": {"jelly": true, "jellyCount": 3}}
```

## Tela em branco do GNOME

A tela em branco do GNOME é separada do lançador. Ela fica em **Configurações → Energia → Tela em branco**.

- Se estiver com um tempo menor que `IDLE_MINUTES`, a tela apaga antes do protetor aparecer.
- Se estiver em "Nunca", o reef roda até você mexer no computador. Em notebook, isso gasta CPU e bateria.

## Desinstalação

```
Linux/uninstall.sh
```

Remove os arquivos instalados e para o serviço. Mantém `~/.config/ascii-reef/`.

## Não portado

- Janela de Opções do macOS (use `settings.json`)
- Peixes distintos em cada monitor
- `reefctl`
- Ferramentas de promo e de miniatura
