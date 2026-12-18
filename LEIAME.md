# Acesso Remoto v1.1.0 (Sunshine + Moonlight + Tailscale)

Transforma o PC em **host** (outros acessam ele) e **cliente** (ele acessa outros), por uma rede privada Tailscale. Funciona como o AnyDesk: você escolhe o PC e digita **uma senha**.

## Como instalar (em cada PC)
1. Execute `AcessoRemoto-Setup.exe` (ou `src\Instalar.bat` do .zip) e aceite o pedido de administrador.
2. Responda se quer o **monitor virtual** (útil para acessar o PC com o monitor desligado).
3. Escolha a **senha de acesso** deste PC (mínimo 6 caracteres). É ela que você vai digitar nos outros PCs.
4. Faça login no Tailscale quando abrir o navegador. Use a **mesma conta em todos os PCs**.
5. Rodar de novo é seguro (nada é duplicado). Para trocar a senha de acesso, rode o instalador de novo. Log: `C:\ProgramData\AcessoRemoto\instalar.log`.

## Como conectar
Abra **Conectar a outro PC** (Área de Trabalho ou Menu Iniciar), escolha o PC na lista, digite a **senha de acesso dele** (marque "Lembrar neste PC") e clique em **Conectar**. Nas próximas vezes não pergunta mais nada.

Se a senha lembrada deixar de valer (você trocou no outro PC), o app avisa "Senha incorreta" e pede de novo.

## Problemas
Log do Conectar: `%LOCALAPPDATA%\AcessoRemoto\conectar.log` (nunca contém senhas).

## Segurança
- O painel do Sunshine (porta 47990) só responde a este PC e à rede Tailscale; uma regra de firewall bloqueia o resto.
- O Tailscale roda em modo *unattended*: funciona antes do login do Windows.
- A senha lembrada fica criptografada (DPAPI) no seu usuário do Windows: `%APPDATA%\AcessoRemoto\senhas.dat`.
- Não compartilhe sua conta Tailscale nem a senha de acesso.
