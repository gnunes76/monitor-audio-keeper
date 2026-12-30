# monitor-audio-keeper

[English](README.md)

Traz de volta a saída de som do monitor quando o Windows a perde depois que ele é desligado e ligado, e mantém a saída que você tinha escolhido.

## É o seu problema?

- Você desliga e liga o monitor, a imagem volta, mas ele não aparece mais na lista de saídas de som.
- Com o monitor desligado, o som vai para o laptop e depois some. Acontece quando o monitor está ligado por dois cabos: um deles continua parecendo conectado, e o Windows manda o som para o monitor desligado.

## Compatibilidade

| Áudio de vídeo | Situação |
|---|---|
| Intel | Suportado |
| AMD, NVIDIA | Não testado, sem garantia. O instalador avisa e continua. |

Testado em um computador até agora: HP EliteBook 840 G9, dock HP USB-C G5 e Samsung U32J590 (DisplayPort e HDMI), Windows 11. Hibernação, reinício e PIP/PBP ainda não foram testados. Relatos de outros computadores são bem-vindos.

Precisa do Windows 10 versão 2004 ou mais novo e de permissão de administrador.

## Instalação

Com o monitor ligado, abra o PowerShell e execute:

```powershell
irm https://raw.githubusercontent.com/gnunes76/monitor-audio-keeper/main/install.ps1 | iex
```

1. Aceite o pedido de administrador.
2. Na nova janela, confira se as duas tarefas aparecem como `Running`.
3. Desligue o monitor, espere 30 segundos e ligue de novo, uma vez.

O último passo ensina à ferramenta como o seu monitor informa que foi desligado, o que não dá para saber antes. A proteção completa começa depois dele.

Para remover tudo:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/gnunes76/monitor-audio-keeper/main/install.ps1))) -Action Uninstall
```

Para trazer o som de volta manualmente, use o mesmo comando com `-Action Restore`.

### Sem o comando

O comando baixa este repositório e o executa como administrador. Se preferir ler o código antes, baixe o repositório, extraia os arquivos e dê dois cliques em **`Install.cmd`**. O **`Uninstall.cmd`** e o **`Restore.cmd`** fazem as outras duas ações.

## O que ela faz

| Quando | Resultado |
|---|---|
| Monitor desligado, com o som nele | O som vai para a última outra saída usada e fica lá |
| Monitor ligado, com o som antes nele | O som volta para o monitor |
| Monitor ligado, com outra saída em uso | A sua saída é mantida |
| Monitor ligado sem áudio | Depois de 8 segundos, o áudio de vídeo é reiniciado, no máximo duas vezes |

São duas tarefas agendadas: uma roda como SYSTEM e restaura a saída; a outra roda na sua sessão e cuida da seleção. Ela não remove dispositivos nem altera drivers.

## Limitações

- Contorna a falha, mas não corrige a causa.
- A troca da saída padrão usa a `IPolicyConfig`, interface que a Microsoft não documenta. Uma atualização do Windows pode quebrar essa parte.
- Se o seu monitor nunca parecer desconectado quando está desligado, a ferramenta não tem como perceber. Use `-Action Restore`.
- Mudar o modo de imagem (PIP/PBP) pode parecer um desligamento.
- Uma saída escolhida até uns 10 segundos depois que o áudio do monitor volta pode ser desfeita.
- Se o monitor for a única saída, o player pode pausar enquanto ele estiver desligado.

## Logs

- `C:\Program Files\MonitorAudioKeeper\MonitorAudioKeeper.log`: saídas restauradas
- `%LOCALAPPDATA%\MonitorAudioKeeper.log`: saídas selecionadas

Eles contêm os nomes dos seus dispositivos de som. Leia antes de compartilhar.

## Créditos

Criado por Gleydson Nunes, que encontrou o problema, definiu as regras e testou no equipamento real. O código e a documentação foram escritos com o [Claude](https://claude.ai), da Anthropic.

## Licença

[MIT](LICENSE), de Gleydson Nunes. Use, modifique e compartilhe à vontade, mantendo o aviso de autoria.
