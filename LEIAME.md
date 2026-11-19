# Acesso Remoto (Sunshine + Moonlight + Tailscale)

Transforma o PC em **host** (outros acessam ele) e **cliente** (ele acessa outros), por uma rede privada Tailscale.

## Como instalar
1. Execute `AcessoRemoto-Setup.exe` (ou `src\Instalar.bat` do .zip) e aceite o pedido de administrador.
2. Responda se quer o **monitor virtual** (útil para acessar o PC com o monitor desligado).
3. Quando aparecer o endereço de login do Tailscale, entre com a sua conta (ele abre no navegador). Use a **mesma conta nos dois PCs**.
4. Abra `https://localhost:47990` e crie usuário e senha do painel do Sunshine (só no 1º acesso).
5. Repita tudo no outro PC. Rodar de novo é seguro (nada é duplicado). Log: `C:\ProgramData\AcessoRemoto\instalar.log`.

## Como conectar
Abra **Conectar a outro PC** (Área de Trabalho ou Menu Iniciar), escolha o PC na lista (ou digite o nome/IP Tailscale), escolha resolução/FPS e clique em **Conectar**.

## Primeiro pareamento
Na primeira vez com cada PC, o app pede o **usuário e senha do painel do Sunshine do PC de destino**, envia o PIN sozinho e pareia. Se não der, abre o painel no navegador e mostra o PIN para você digitar. As próximas conexões são diretas.

## Segurança
- O painel do Sunshine (porta 47990) só responde a este PC e à rede Tailscale; uma regra de firewall bloqueia o resto ("AcessoRemoto - Painel Sunshine so via Tailscale").
- O Tailscale roda em modo *unattended*: funciona antes do login do Windows.
- Mantenha senha forte no painel do Sunshine e não compartilhe sua conta Tailscale.
