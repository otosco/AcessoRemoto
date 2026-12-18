<p align="center"><a href="https://github.com/otosco/SunMoonDesk"><img src="docs/brand/banner.png" alt="SunMoonDesk - acesso remoto de baixa latência entre seus PCs" width="100%"></a></p>

# SunMoonDesk

[English](README.md) · **Português** · [Español](README.es.md)

**Acesso remoto de baixa latência entre seus PCs — Sunshine + Moonlight + Tailscale**

> Antes chamado **Acesso Remoto**. É o mesmo projeto, com nome e visual novos: se você já instalou, é só rodar o novo instalador, que atualiza por cima.

**[Baixar SunMoonDesk-Setup.exe](https://github.com/otosco/SunMoonDesk/releases/latest/download/SunMoonDesk-Setup.exe)** · [Todas as versões](https://github.com/otosco/SunMoonDesk/releases)

Acesse seus PCs Windows de qualquer lugar, com a fluidez de um jogo e o login de um AnyDesk: **escolha o PC, digite a senha, pronto.**

Gratuito, sem licença e sem servidor de terceiros no meio da sua imagem. Por baixo, usa programas de código aberto:

| Componente | Papel |
|---|---|
| [Sunshine](https://github.com/LizardByte/Sunshine) | Transmite a tela deste PC (usa a placa de vídeo: NVIDIA, AMD ou Intel) |
| [Moonlight](https://moonlight-stream.org) | Mostra a tela do outro PC e envia mouse e teclado |
| [Tailscale](https://tailscale.com) | Cria uma rede privada e criptografada entre os seus PCs, sem abrir portas no roteador |
| [Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver) | Monitor virtual opcional, para usar um PC com o monitor desligado |

### Por que baixa latência

- **Codificação por hardware no PC que transmite.** O Sunshine usa o codificador de vídeo da placa de vídeo (**NVENC** na NVIDIA, **AMF** na AMD, **Quick Sync** na Intel): cada quadro é comprimido em poucos milissegundos, sem pesar no processador.
- **Transmissão moderna.** O Moonlight também decodifica por hardware e pode usar **H.265 (HEVC)** ou **AV1** quando os dois PCs aceitam, com até **120 FPS** e **4K**.
- **Conexão direta.** O Tailscale (WireGuard) tenta ligar os dois PCs **ponto a ponto**: sempre que o caminho direto é possível, nenhum servidor intermediário toca no seu vídeo (se não der, ele usa um retransmissor, que é mais lento).

O programa fala **português (Brasil), inglês e espanhol** e escolhe sozinho o idioma do seu Windows.

![Janela do Conectar](docs/img/pt/conectar.png)

---

## Antes de começar

- Windows 10 ou 11 (64 bits) com permissão de administrador.
- Uma conta gratuita no **Tailscale** (dá para entrar com Google, Microsoft ou GitHub). **Use a mesma conta em todos os seus PCs.**

## 1. Instalar (em cada PC)

1. Baixe o **`SunMoonDesk-Setup.exe`** na [última release](https://github.com/otosco/SunMoonDesk/releases/latest) e dê dois cliques.
2. O Windows vai pedir permissão de administrador: aceite.
3. Na janela de instalação, deixe **Monitor virtual** desmarcado, a não ser que vá usar o PC com o monitor desligado (ele instala um driver extra, por isso é uma opção avançada).
4. Clique em **Instalar** e acompanhe as etapas. Quando pedir, **entre no Tailscale**: o navegador abre sozinho, e a janela também mostra o link.
5. Escolha uma **senha de acesso** para **este PC** (mínimo 6 caracteres). É ela que você vai digitar quando quiser entrar nele de outro lugar.
6. A tela final mostra o **nome e o IP Tailscale deste PC** (com botão **Copiar**). Anote.

| Opções | Andamento |
|---|---|
| ![Opções da instalação](docs/img/pt/instalador-opcoes.png) | ![Andamento da instalação](docs/img/pt/instalador-progresso.png) |

| Senha de acesso | Concluído |
|---|---|
| ![Janela da senha de acesso](docs/img/pt/senha.png) | ![Instalação concluída](docs/img/pt/instalador-final.png) |

> Pode rodar o instalador de novo sem medo: ele não duplica nada. Rodar de novo também é o jeito de **atualizar** para uma versão nova. Para só trocar a senha, use **Trocar senha de acesso** na janela do Conectar (veja abaixo).

### "O Windows protegeu o computador" (SmartScreen)

Na primeira vez que você abre o `.exe`, o Windows pode mostrar uma tela azul **"O Windows protegeu o computador"**. Isso acontece porque o arquivo não tem assinatura digital paga (que custa centenas de dólares por ano), e não porque algo esteja errado. Para continuar:

1. Clique em **Mais informações**.
2. Clique em **Executar assim mesmo**.

Se quiser ter certeza de que o arquivo é o publicado aqui, confira a impressão digital SHA-256 dele. A página da release mostra o valor esperado. No PowerShell, na pasta onde baixou:

```powershell
Get-FileHash .\SunMoonDesk-Setup.exe -Algorithm SHA256
```

O `Hash` que aparece precisa ser idêntico ao SHA-256 das notas da release. Se for diferente, não execute o arquivo.

## 2. Conectar

1. Abra o **SunMoonDesk** (ícone na Área de Trabalho ou no menu Iniciar; abre a janela do Conectar).
2. Escolha o PC na lista (ela mostra quais estão online).
3. Digite a **senha de acesso daquele PC** e deixe marcado **"Lembrar neste PC"**.
4. Clique em **Conectar**. A tela do outro PC abre.

Na primeira vez ele faz o pareamento sozinho, em alguns segundos. Nas próximas, é só escolher o PC e clicar em Conectar.

**Atalhos durante a conexão (Moonlight):**

| Atalho | O que faz |
|---|---|
| `Ctrl + Alt + Shift + Q` | Desconectar |
| `Ctrl + Alt + Shift + Z` | Soltar o mouse e o teclado |
| `Ctrl + Alt + Shift + X` | Alternar tela cheia / janela |
| `Ctrl + Alt + Shift + S` | Mostrar estatísticas (latência, FPS) |
| `Ctrl + Alt + Shift + D` | Minimizar a janela da conexão |
| `Ctrl + Alt + Shift + V` | Digitar no outro PC o texto copiado neste PC (colar) |
| `Ctrl + Alt + Shift + M` | Trocar o modo do mouse (capturado ou controle direto) |
| `Ctrl + Alt + Shift + C` | Mostrar/ocultar o cursor deste PC no modo de mouse para área de trabalho remota |
| `Ctrl + Alt + Shift + L` | Prender/soltar o mouse dentro da imagem (requer "Otimizar mouse para área de trabalho remota" nas configurações do Moonlight) |

**Tela de toque (notebook com touch, celular, tablet):** no modo *trackpad*, arraste para mover o cursor, toque com 1 dedo = clique, segure 1 dedo e toque com outro = clique direito, arraste com 2 dedos = rolar. No celular, toque com 3 dedos abre o teclado.

Lista oficial completa: [guia do Moonlight](https://github.com/moonlight-stream/moonlight-docs/wiki/Setup-Guide#keyboardmousegamepad-input-options).

### O painel "Este PC"

No rodapé da janela do Conectar:

- **Este PC**: nome e IP Tailscale, com botão **Copiar** (copia `nome (IP)`, bom para mandar a um amigo).
- **Trocar senha de acesso**: pede permissão de administrador e abre a janela de senha. A senha é aplicada e conferida para você (leva até cerca de um minuto e meio, porque o Sunshine reinicia).
- **Parear celular / tablet**: mostra o IP deste PC (ou de outro PC da sua rede) com QR code e envia o PIN que o Moonlight do celular mostrou (veja "Pelo celular ou tablet").
- **Aviso de atualização**: quando sai uma versão nova, aparece um link no rodapé ("Nova versão X disponível"). Ele só consulta a página pública de releases do GitHub; sem internet, nada acontece.

## 3. Usar com amigos ou família

Cada pessoa instala nos próprios PCs, com a **própria conta do Tailscale** e as **próprias senhas**. Entre contas diferentes os PCs não se enxergam. Isso é proposital.

Para deixar um amigo acessar **um** PC seu:

1. Entre em [login.tailscale.com/admin/machines](https://login.tailscale.com/admin/machines).
2. No PC que quer emprestar, clique em **⋯ → Share** e envie o convite para o amigo.
3. O amigo aceita, e o seu PC aparece na lista do Conectar dele.
4. Passe a **senha de acesso** desse PC para ele.

Ele enxerga **só** esse PC, não o resto da sua rede. Para cortar o acesso, remova o compartilhamento no mesmo lugar e troque a senha de acesso.

## Pelo celular ou tablet (iPhone ou Android)

1. No celular, instale os apps **Tailscale** e **Moonlight** e entre no Tailscale com a mesma conta.
2. No Moonlight, toque em **+**, digite o IP do PC (`100.x.x.x`) e toque no PC que aparecer. O Moonlight mostra um **PIN de 4 dígitos**.
3. No PC, abra o **Conectar** e clique em **Parear celular / tablet**. A janela já mostra o IP em letras grandes (com botão **Copiar** e um QR code para ler com a câmera), e você pode escolher qual PC o celular vai acessar. Digite o PIN e clique em **Parear**.

![Janela Parear celular / tablet](docs/img/pt/parear-celular.png)

Pronto: no celular, toque no PC para conectar. Isso só é feito uma vez por aparelho.

> Plano B, sem o programa: no navegador do celular, abra `https://<IP do PC>:47990/pin`, entre com o usuário **`acesso`** e a senha de acesso e digite o PIN.

---

## É seguro?

- **Duas barreiras.** Para chegar ao seu PC, a pessoa precisa estar na sua rede Tailscale (só os seus aparelhos e quem você compartilhou) **e** saber a senha de acesso daquele PC.
- **Nada exposto na internet.** Não abre portas no roteador. O painel do Sunshine só responde ao próprio PC e à rede Tailscale (há uma regra no Firewall do Windows para isso).
- **Tudo criptografado.** O Tailscale cria um túnel criptografado (WireGuard) direto entre os PCs, e o pareamento usa certificados.
- **Senha protegida.** A senha lembrada no Conectar fica criptografada pelo Windows (DPAPI) e só abre no seu usuário. Nenhum log grava senhas.
- **Este repositório não guarda dado nenhum** de quem instala: nome, IP, conta e senha ficam só nos PCs de cada um. Os prints aqui usam nomes e IPs inventados.

**Recomendações:** use uma senha de acesso diferente da senha do Windows, não compartilhe sua conta do Tailscale e troque a senha de acesso se alguém não deve mais entrar.

---

## Problemas comuns

| Sintoma | O que fazer |
|---|---|
| O PC não aparece na lista | Ele precisa estar ligado e logado no Tailscale com a **mesma conta** (ou compartilhado com você). Clique em **Atualizar**. |
| "Senha incorreta" | Confira a senha de acesso **do outro PC**. Se esqueceu, abra o Conectar naquele PC e use **Trocar senha de acesso**. |
| "Não consegui falar com…" | O outro PC está desligado, sem internet ou com o Tailscale desconectado (ícone do Tailscale perto do relógio). |
| O PC aparece online mas não conecta | O Sunshine dele não respondeu. No outro PC: rode o instalador do SunMoonDesk de novo (ele libera o firewall para o Tailscale e reinicia o Sunshine). Se tiver antivírus com firewall próprio, libere o Sunshine nele. |
| O pedido de pareamento não aparece / "PC inesperado" (`Found unexpected PC`) | Acontece quando o outro PC mudou de identidade (ex.: Sunshine reinstalado ou senha trocada em versão antiga) e o Moonlight ainda guarda o cadastro velho dele. A partir da v1.3.2 o **Conectar resolve sozinho**: detecta, apaga só esse PC do cadastro do Moonlight e refaz o pareamento. Plano B manual: abra o Moonlight, clique com o botão direito no PC e escolha **Excluir PC** (Delete PC); depois conecte de novo pelo Conectar. |
| Imagem travando | No Moonlight, ⚙ → baixe a **taxa de bits** (ex.: 10–20 Mbps) ou a resolução. |
| Tela preta com o monitor desligado | Rode o instalador de novo, marque **Monitor virtual** (avançado) e instale. |
| A janela do instalador não aparece | Rode `Instalar.bat -SemJanela` (do zip) para ver a versão em console; o log fica em `C:\ProgramData\AcessoRemoto\instalar.log`. |

**Logs (nenhum contém senha).** As pastas de dados mantêm de propósito o nome antigo `AcessoRemoto`, para que quem instalou antes da troca de nome atualize por cima:
- Instalador: `C:\ProgramData\AcessoRemoto\instalar.log`
- Conectar: `%LOCALAPPDATA%\AcessoRemoto\conectar.log`

## Desinstalar

Abra **Configurações → Aplicativos → Aplicativos instalados → SunMoonDesk → Desinstalar**. Uma janela deixa você escolher o que remover:

![Desinstalador](docs/img/pt/desinstalador.png)

- **SunMoonDesk** (atalhos, pasta do programa, regra de firewall do painel, senhas lembradas): sempre.
- **Sunshine**, **Moonlight** e o **monitor virtual** (se instalado): marcados por padrão.
- **Tailscale**: **desmarcado** por padrão, porque remover corta o acesso remoto (e outros programas seus podem usá-lo).

Ele pede confirmação antes de fazer qualquer coisa.

---

<details>
<summary>Para quem quer mexer no código</summary>

- `src/instalar.ps1`: instalador com janela (winget, serviço, firewall, encoder pela GPU, Tailscale, senha de acesso, atalhos, entrada em "Aplicativos"). Parâmetros: `-SemJanela` (console), `-MonitorVirtual` / `-SemMonitorVirtual`, `-SenhaAcesso`, `-SoSenha`, `-Idioma pt|en|es`.
- `src/conectar.ps1`: janela do Conectar (SunMoonDesk) (lista do Tailscale, pareamento automático, Moonlight, painel "Este PC", aviso de atualização).
- `src/desinstalar.ps1`: o desinstalador registrado em Aplicativos do Windows.
- `src/idioma.ps1`: traduções (`T 'chave'`; tabelas pt, en, es). `src/comum.ps1`: funções compartilhadas. `src/tema.ps1`: o tema visual (paleta, controles desenhados, cabeçalho). `src/sunmoondesk.ico`: o ícone (imagens da marca em `docs/brand`). `src/versao.txt`: o número de versão, em um só lugar.
- `build.ps1`: gera `dist/SunMoonDesk-Setup.exe` (IExpress, nativo do Windows) e `dist/SunMoonDesk.zip`.
- `tools/testes.ps1`: testes (parse, chaves de idioma, funções puras, janelas em modo demo, prints sem dados reais; `-ComBuild` também gera e abre o exe). `tools/gerar-prints.ps1`: refaz `docs/img` a partir das janelas reais com dados inventados (`-Demo`).
- Releases: envie uma tag `vX.Y.Z` igual à de `src/versao.txt`; o `.github/workflows/release.yml` compila o exe e publica com o SHA-256.

Só PowerShell 5.1 e ferramentas que já vêm no Windows; não precisa instalar nada para compilar.
</details>

## Licença

[MIT](LICENSE)
