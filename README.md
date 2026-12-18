# Acesso Remoto

Acesse seus PCs Windows de qualquer lugar, com a fluidez de um jogo e o login de um AnyDesk: **escolha o PC, digite a senha, pronto.**

Gratuito, sem licença e sem servidor de terceiros no meio da sua imagem. Por baixo, usa três programas de código aberto:

| Programa | Papel |
|---|---|
| [Sunshine](https://github.com/LizardByte/Sunshine) | Transmite a tela deste PC (usa a placa de vídeo: NVIDIA, AMD ou Intel) |
| [Moonlight](https://moonlight-stream.org) | Mostra a tela do outro PC e envia mouse e teclado |
| [Tailscale](https://tailscale.com) | Cria uma rede privada e criptografada entre os seus PCs, sem abrir portas no roteador |

---

## Antes de começar

- Windows 10 ou 11 (64 bits) com permissão de administrador.
- Uma conta gratuita no **Tailscale** (dá para entrar com Google, Microsoft ou GitHub). **Use a mesma conta em todos os seus PCs.**

## 1. Instalar (em cada PC)

1. Baixe o **`AcessoRemoto-Setup.exe`** na página de [Releases](../../releases/latest) e dê dois cliques.
2. Aceite o aviso do Windows pedindo permissão de administrador.
3. **Monitor virtual:** responda **Não**, a não ser que vá usar o PC com o monitor desligado.
4. **Login do Tailscale:** o navegador abre sozinho. Entre com a sua conta.
5. **Senha de acesso:** escolha uma senha para **este PC** (mínimo 6 caracteres). É ela que você vai digitar quando quiser entrar nele de outro lugar.
6. No fim aparece um resumo com o **nome deste PC**. Anote.

> Pode rodar o instalador de novo sem medo: ele não duplica nada. Rodar de novo também é o jeito de **trocar a senha de acesso** ou **atualizar** para uma versão nova.

## 2. Conectar

1. Abra **"Conectar a outro PC"** (ícone na Área de Trabalho).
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

## 3. Usar com amigos ou família

Cada pessoa instala nos próprios PCs, com a **própria conta do Tailscale** e as **próprias senhas**. Entre contas diferentes os PCs não se enxergam. Isso é proposital.

Para deixar um amigo acessar **um** PC seu:

1. Entre em [login.tailscale.com/admin/machines](https://login.tailscale.com/admin/machines).
2. No PC que quer emprestar, clique em **⋯ → Share** e envie o convite para o amigo.
3. O amigo aceita, e o seu PC aparece na lista do Conectar dele.
4. Passe a **senha de acesso** desse PC para ele.

Ele enxerga **só** esse PC, não o resto da sua rede. Para cortar o acesso, remova o compartilhamento no mesmo lugar e troque a senha de acesso.

## Pelo celular (iPhone ou Android)

1. Instale os apps **Tailscale** e **Moonlight** e entre no Tailscale com a mesma conta.
2. No Moonlight, toque em **+** e digite o IP Tailscale do PC (`100.x.x.x`, aparece no app do Tailscale).
3. O Moonlight mostra um PIN. No navegador do celular, abra `https://<IP do PC>:47990/pin`, entre com usuário **`acesso`** e a senha de acesso, digite o PIN e um nome qualquer.

Isso só é feito uma vez por aparelho.

---

## É seguro?

- **Duas barreiras.** Para chegar ao seu PC, a pessoa precisa estar na sua rede Tailscale (só os seus aparelhos e quem você compartilhou) **e** saber a senha de acesso daquele PC.
- **Nada exposto na internet.** Não abre portas no roteador. O painel do Sunshine só responde ao próprio PC e à rede Tailscale (há uma regra no Firewall do Windows para isso).
- **Tudo criptografado.** O Tailscale cria um túnel criptografado (WireGuard) direto entre os PCs, e o pareamento usa certificados.
- **Senha protegida.** A senha lembrada no Conectar fica criptografada pelo Windows (DPAPI) e só abre no seu usuário. Nenhum log grava senhas.
- **Este repositório não guarda dado nenhum** de quem instala: nome, IP, conta e senha ficam só nos PCs de cada um.

**Recomendações:** use uma senha de acesso diferente da senha do Windows, não compartilhe sua conta do Tailscale e troque a senha de acesso se alguém não deve mais entrar.

---

## Problemas comuns

| Sintoma | O que fazer |
|---|---|
| O PC não aparece na lista | Ele precisa estar ligado e logado no Tailscale com a **mesma conta** (ou compartilhado com você). Clique em **Atualizar**. |
| "Senha incorreta" | Confira a senha de acesso **do outro PC**. Se esqueceu, rode o instalador naquele PC e escolha outra. |
| "Não consegui falar com…" | O outro PC está desligado, sem internet ou com o Tailscale desconectado (ícone do Tailscale perto do relógio). |
| Imagem travando | No Moonlight, ⚙ → baixe a **taxa de bits** (ex.: 10–20 Mbps) ou a resolução. |
| Tela preta com o monitor desligado | Rode o instalador de novo e responda **Sim** ao monitor virtual. |

**Logs (nenhum contém senha):**
- Instalador: `C:\ProgramData\AcessoRemoto\instalar.log`
- Conectar: `%LOCALAPPDATA%\AcessoRemoto\conectar.log`

## Desinstalar

Em **Configurações → Aplicativos**, desinstale **Sunshine**, **Moonlight** e **Tailscale** (e **Virtual Display Driver**, se instalou). Depois apague a pasta `C:\Program Files\AcessoRemoto` e o atalho "Conectar a outro PC".

---

<details>
<summary>Para quem quer mexer no código</summary>

- `src/instalar.ps1`: instalador (winget, serviço, firewall, encoder pela GPU, Tailscale, senha de acesso).
- `src/conectar.ps1`: janela "Conectar a outro PC" (lista do Tailscale, pareamento automático, Moonlight).
- `build.ps1`: gera `dist/AcessoRemoto-Setup.exe` (IExpress, nativo do Windows) e `dist/AcessoRemoto.zip`.

Só PowerShell 5.1 e ferramentas que já vêm no Windows; não precisa instalar nada para compilar.
</details>
