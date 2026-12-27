# Quest 3 / 3S + SteamVR no Linux do PS5

*[Read in English](README.md)*

Um script que aplica todas as correções que precisamos para usar um Quest 3S com o SteamVR (Steam Link) num PS5 com Linux.

| Sintoma | Parte | O que faz |
|---|---|---|
| Imagem rosa, ou muito pixelada | `color` | Compila um driver de vídeo corrigido (RADV, Mesa 26.3.2), usado **só pelo SteamVR** |
| No cabo o Quest só carrega, ou a Steam não o encontra | `cable` | Ajuste USB para o Quest e perfil de rede para o cabo |
| Travadinhas ao mexer a cabeça | `smooth` | 150 Mb/s fixos, 72 Hz, resolução 100% |
| Funcionava e parou depois de ligar o firewall | `firewall` | Libera o Steam Link no ufw ou firewalld e confere se as regras carregaram de verdade |

## Como usar

Abra o SteamVR uma vez, depois feche a **Steam por completo** e rode com o seu usuário normal (sem `sudo`; ele pede a senha quando precisar):

```bash
git clone https://github.com/cptlamarca/ps5-linux-quest-steamvr.git
cd ps5-linux-quest-steamvr
bash install.sh
```

Depois tire e recoloque o cabo do Quest, abra a Steam e o SteamVR, e abra o Steam Link no Quest.

```bash
bash install.sh --check              # mostra o que está ativo; não muda nada
bash install.sh cable firewall       # só algumas partes
bash install.sh smooth --rate 120 --hz 80
bash install.sh --test               # testa a cor do codificador (precisa de ffmpeg com hevc_vulkan)
bash install.sh --undo               # desfaz tudo, ou só as partes citadas
```

Pode rodar de novo sem problema. Compilar o driver precisa de internet e de alguns GB livres em `/var/tmp`.

## Testado em

PS5 CFI-1215A, BigLinux (base Arch/Manjaro), kernel `linux-ps5` 7.3.3, Mesa 26.3.2, SteamVR 2.19.7, **Quest 3S**, cabo numa porta USB traseira.

**Não testado:** Quest 3 (os códigos USB podem ser outros, veja `lib/root.sh`), outros modelos de PS5, Debian/Ubuntu e Fedora (as listas de pacotes estão prontas, mas ninguém rodou), firewalld e Steam em Flatpak (sem suporte). Relatos são bem-vindos.

## Detalhes

**Cor.** No PS5, o codificador HEVC estraga a cor em todo quadro P: o erro bate com o chip lendo o brilho do quadro anterior como se fosse cor. H.264 e quadros independentes saem certos. O patch é um contorno, não a solução definitiva: faz todo quadro HEVC ser independente, sobe a altura máxima para 4096 (o SteamVR empilha quatro imagens, e com 2304 cada uma caía para 576 pixels) e desliga o HRD para a taxa ser usada de verdade. O driver do sistema não é trocado. O SteamVR recebe o corrigido pela opção de inicialização `VK_DRIVER_FILES=… %command%`; as outras opções são mantidas.

**Cabo.** Às vezes o Quest não responde quando o kernel pede os nomes das interfaces USB, e fica reiniciando em ciclo. O ajuste `2833:5013:d,2833:5018:d` manda o kernel não pedir. O perfil de rede usa só IPv6 local, porque com IPv4 no cabo a Steam não achava o Quest.

**Suavidade.** Com todos os quadros independentes, 200 Mb/s sobrecarregava o Quest e 100 Mb/s ficava pixelado; 150 foi o melhor equilíbrio aqui. Se travar, abaixe o `--rate`. Em `~/.local/share/Steam/logs/driver_vrlink.txt`, `DecodeSlow` indica taxa alta demais e `AppSlow` indica jogo pesado.

**Firewall.** Abre UDP 27031-27036, TCP 27036-27037 e UDP 10400-10401 só para o cabo e redes privadas, e nunca liga um firewall. O kernel `linux-ps5` 7.3.3 vem sem dois módulos de que o ufw precisa (`xt_hl` e `ip6t_rt`); o script compila os dois. Depois de atualizar o kernel, rode `bash install.sh firewall` de novo.

Cópias dos arquivos da Steam ficam em `~/.local/share/ps5-quest-vr/`. Elas podem conter dados da conta: não publique.

## Licença

Scripts: MIT. O patch do Mesa segue a licença do Mesa (MIT). Os módulos do kernel são baixados do kernel.org (GPL-2.0) e não fazem parte deste repositório.

Sem ligação com Sony, Meta ou Valve. Investigado e escrito com a ajuda do Claude Code.
