# PromoBotGT - icone na bandeja do Windows (perto do relogio).
# Roda o bot escondido (sem janela preta) e oferece no clique direito:
#   Abrir painel | Procurar atualizacoes | Encerrar
# Usa so o que ja vem no Windows (PowerShell + Windows Forms).
param([switch]$Inicio)  # -Inicio: aberto junto com o Windows (nao abre o navegador nem pergunta de atualizacao)

$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
# Esconde a propria janela do PowerShell, se o Windows tiver mostrado uma.
try {
  Add-Type -Namespace PromoBotGT -Name Janela -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
'@
  $janela = [PromoBotGT.Janela]::GetConsoleWindow()
  if ($janela -ne [IntPtr]::Zero) { [PromoBotGT.Janela]::ShowWindow($janela, 0) | Out-Null }
} catch {}

$raiz = Split-Path -Parent $PSScriptRoot
Set-Location $raiz
# Portatil: usa o Node.js proprio (pasta node ao lado da pasta app).
$nodeProprio = Join-Path (Split-Path -Parent $raiz) 'node'
if (Test-Path (Join-Path $nodeProprio 'node.exe')) { $env:PATH = "$nodeProprio;$env:PATH" }
if ($env:ABRIR_NAVEGADOR -eq 'false') { $Inicio = $true }
# Atualizacao trouxe um PromoBotGT.exe novo enquanto ele estava aberto? Troca agora.
$exeNovo = Join-Path $raiz 'PromoBotGT.exe.novo'
if (Test-Path $exeNovo) { try { Move-Item -Force $exeNovo (Join-Path $raiz 'PromoBotGT.exe') } catch {} }
$titulo = 'PromoBotGT'
$arquivoLog = Join-Path $raiz 'data\bandeja.log'
New-Item -ItemType Directory -Force -Path (Join-Path $raiz 'data') | Out-Null

function Endereco-Painel {
  try { return (Get-Content (Join-Path $raiz 'data\painel.json') -Raw | ConvertFrom-Json).url } catch {}
  $porta = 3000
  try {
    $linha = Select-String -Path (Join-Path $raiz '.env') -Pattern '^\s*PAINEL_PORTA\s*=\s*(\d+)' | Select-Object -First 1
    if ($linha) { $porta = $linha.Matches[0].Groups[1].Value }
  } catch {}
  return "http://localhost:$porta"
}

# ---------- So um PromoBotGT por vez: se ja estiver aberto, so abre o painel ----------
$novo = $false
$trava = New-Object System.Threading.Mutex($true, 'Local\PromoBotGT-bandeja', [ref]$novo)
if (-not $novo) {
  if (-not $Inicio) { Start-Process (Endereco-Painel) }
  exit 0
}
# Guarda como este arquivo estava ao abrir: se uma atualizacao mudar ele, a bandeja se reabre.
$script:versaoBandeja = try { (Get-FileHash -LiteralPath $PSCommandPath).Hash } catch { '' }

# ---------- Janelinhas ----------
# Dono invisivel "sempre na frente": as janelinhas nao ficam escondidas atras de outras.
$script:dono = New-Object System.Windows.Forms.Form
$script:dono.TopMost = $true
$script:dono.ShowInTaskbar = $false
function Perguntar($texto, $botoes = 'YesNo', $icone = 'Question') {
  return [System.Windows.Forms.MessageBox]::Show($script:dono, $texto, $titulo,
    [System.Windows.Forms.MessageBoxButtons]::$botoes, [System.Windows.Forms.MessageBoxIcon]::$icone)
}
# Janelinha com os botoes "Sim" e "Cancelar" (a MessageBox do Windows nao tem esse par).
function Perguntar-SimCancelar($texto) {
  $f = New-Object System.Windows.Forms.Form
  $f.Text = $titulo
  $f.FormBorderStyle = 'FixedDialog'
  $f.StartPosition = 'CenterScreen'
  $f.MaximizeBox = $false
  $f.MinimizeBox = $false
  $f.TopMost = $true
  $f.ShowInTaskbar = $false
  $f.Font = New-Object System.Drawing.Font('Segoe UI', 10)
  $f.ClientSize = New-Object System.Drawing.Size(380, 140)
  $rotulo = New-Object System.Windows.Forms.Label
  $rotulo.Text = $texto
  $rotulo.SetBounds(16, 14, 350, 72)
  $f.Controls.Add($rotulo)
  $sim = New-Object System.Windows.Forms.Button
  $sim.Text = 'Sim'
  $sim.DialogResult = [System.Windows.Forms.DialogResult]::Yes
  $sim.SetBounds(186, 96, 84, 30)
  $f.Controls.Add($sim)
  $cancelar = New-Object System.Windows.Forms.Button
  $cancelar.Text = 'Cancelar'
  $cancelar.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
  $cancelar.SetBounds(280, 96, 84, 30)
  $f.Controls.Add($cancelar)
  $f.AcceptButton = $sim
  $f.CancelButton = $cancelar
  $r = $f.ShowDialog()
  $f.Dispose()
  return $r
}
function Avisar($texto, $icone = 'Info') {
  $script:icone.BalloonTipTitle = $titulo
  $script:icone.BalloonTipText = $texto
  $script:icone.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::$icone
  $script:icone.ShowBalloonTip(5000)
}

# ---------- O bot (node), escondido ----------
$script:bot = $null
$script:parando = $false
function Iniciar-Bot([bool]$abrirNavegador) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $env:ComSpec
  # A saida vai para data\bandeja.log (os detalhes ficam no painel, em Configuracoes > Logs).
  $psi.Arguments = '/d /c node src\index.js > "' + $arquivoLog + '" 2>&1'
  $psi.WorkingDirectory = $raiz
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.EnvironmentVariables['PROMOBOTGT_BANDEJA'] = '1'
  $psi.EnvironmentVariables['ABRIR_NAVEGADOR'] = $(if ($abrirNavegador) { 'true' } else { 'false' })
  $script:parando = $false
  $script:bot = [System.Diagnostics.Process]::Start($psi)
}

function Parar-Bot([bool]$desconectar) {
  if (-not $script:bot -or $script:bot.HasExited) { return }
  $script:parando = $true
  $corpo = '{"desconectar":' + $(if ($desconectar) { 'true' } else { 'false' }) + '}'
  try {
    Invoke-RestMethod -Method Post -Uri ((Endereco-Painel) + '/api/encerrar') -ContentType 'application/json' -Body $corpo -TimeoutSec 5 | Out-Null
  } catch {}
  if (-not $script:bot.WaitForExit(20000)) {
    # Nao respondeu: fecha na marra (node e o cmd em volta).
    & taskkill /PID $script:bot.Id /T /F 2>$null | Out-Null
  }
}

# Roda um programa de linha de comando SEM abrir janela nenhuma e devolve a saida.
function Rodar-Escondido($programa, $argumentos, $extraEnv = @{}) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $programa
  $psi.Arguments = $argumentos
  $psi.WorkingDirectory = $raiz
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
  foreach ($k in $extraEnv.Keys) { $psi.EnvironmentVariables[$k] = $extraEnv[$k] }
  $p = [System.Diagnostics.Process]::Start($psi)
  $erro = $p.StandardError.ReadToEndAsync()
  $saida = $p.StandardOutput.ReadToEnd()
  $p.WaitForExit()
  return @{ Codigo = $p.ExitCode; Saida = $saida }
}

# true quando falta alguma dependencia do package.json (ex.: uma nova, depois de atualizar)
function Faltam-Dependencias {
  try {
    $pacote = Get-Content (Join-Path $raiz 'package.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($nome in $pacote.dependencies.PSObject.Properties.Name) {
      if (-not (Test-Path (Join-Path $raiz ('node_modules\' + $nome + '\package.json')))) { return $true }
    }
    return $false
  } catch { return -not (Test-Path (Join-Path $raiz 'node_modules\baileys')) }
}

function Instalar-Dependencias {
  $script:icone.Text = 'PromoBotGT - preparando os arquivos...'
  Rodar-Escondido $env:ComSpec '/d /c npm install --omit=dev --omit=optional --no-fund --no-audit --loglevel=error --silent' | Out-Null
  $script:icone.Text = 'PromoBotGT'
}

# ---------- Atualizacao ----------
function Rodar-Atualizador($extra) {
  $extra.ATUALIZACAO_JSON = '1'
  $r = Rodar-Escondido 'node' 'scripts/atualizar.js' $extra
  $info = $null
  $linha = ($r.Saida -split "`r?`n") | Where-Object { $_ -like '@@PROMOBOTGT *' } | Select-Object -Last 1
  if ($linha) { try { $info = $linha.Substring(13) | ConvertFrom-Json } catch {} }
  return @{ Codigo = $r.Codigo; Info = $info }
}

# A atualizacao trouxe uma bandeja nova? Fecha esta e abre a nova (com o bot junto).
# Sem isso, o menu e as janelinhas continuariam os antigos ate reiniciar o PC.
function Reabrir-SeMudou {
  $agora = try { (Get-FileHash -LiteralPath $PSCommandPath).Hash } catch { '' }
  if (-not $agora -or -not $script:versaoBandeja -or $agora -eq $script:versaoBandeja) { return $false }
  Parar-Bot $false   # mantem o WhatsApp conectado
  try { $script:relogio.Stop() } catch {}
  try { $trava.ReleaseMutex(); $trava.Dispose() } catch {}
  $script:icone.Visible = $false
  $script:icone.Dispose()
  Start-Process powershell.exe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $PSCommandPath + '"'), '-Inicio')
  [System.Windows.Forms.Application]::Exit()
  return $true
}

function Instalar-Atualizacao {
  $botRodando = $script:bot -and -not $script:bot.HasExited
  if ($botRodando) { Parar-Bot $false }   # mantem o WhatsApp conectado
  Avisar 'Instalando a atualização...'
  $r = Rodar-Atualizador @{ ATUALIZACAO_INSTALAR = '1' }
  if ($r.Codigo -eq 10) {
    Instalar-Dependencias
    Avisar 'PromoBotGT atualizado! O painel aberto recarrega sozinho.'
    if (Reabrir-SeMudou) { return }
  } else {
    $msg = if ($r.Info -and $r.Info.mensagem) { $r.Info.mensagem } else { 'Nao deu para atualizar agora.' }
    Perguntar ("Não deu para instalar a atualização.`n`n" + $msg) 'OK' 'Warning' | Out-Null
  }
  if ($botRodando) { Iniciar-Bot $false }
}

# $naHora: pedido pelo menu (sempre procura e sempre responde algo).
function Procurar-Atualizacao([bool]$naHora) {
  $extra = @{ ATUALIZACAO_SO_VERIFICAR = '1' }
  if ($naHora) { $extra.ATUALIZACAO_MANUAL = '1' }
  $r = Rodar-Atualizador $extra
  if ($r.Codigo -eq 10) {
    # ATUALIZACAO_AUTOMATICA=sempre: ja instalou sozinho.
    Instalar-Dependencias
    if (Reabrir-SeMudou) { return }
    return
  }
  if ($r.Codigo -eq 11 -and $r.Info) {
    $lista = @($r.Info.novidades) | Select-Object -First 8 | ForEach-Object { "  - $_" }
    $texto = "Atualização disponível`n`nAlterações nesta versão:`n" + ($lista -join "`n") + "`n`nInstalar a atualização agora?"
    if ((Perguntar $texto 'YesNo' 'Question') -eq 'Yes') { Instalar-Atualizacao }
    return
  }
  if ($naHora) {
    $msg = if ($r.Info -and $r.Info.mensagem) { $r.Info.mensagem } else { 'Não deu para procurar atualizações agora.' }
    $tipo = if ($r.Info -and $r.Info.aviso) { 'Warning' } else { 'Information' }
    Perguntar $msg 'OK' $tipo | Out-Null
  }
}

# ---------- Icone e menu ----------
$script:icone = New-Object System.Windows.Forms.NotifyIcon
$arquivoIcone = Join-Path $raiz 'assets\promobotgt.ico'
if (Test-Path $arquivoIcone) { $script:icone.Icon = New-Object System.Drawing.Icon($arquivoIcone) }
else { $script:icone.Icon = [System.Drawing.SystemIcons]::Application }
$script:icone.Text = 'PromoBotGT'

$menu = New-Object System.Windows.Forms.ContextMenuStrip
# Status no topo do menu: bolinha verde (ok), amarela (esperando) ou vermelha (parado)
function Bolinha($cor) {
  $bmp = New-Object System.Drawing.Bitmap 16, 16
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $pincel = New-Object System.Drawing.SolidBrush $cor
  $g.FillEllipse($pincel, 3, 3, 10, 10)
  $pincel.Dispose(); $g.Dispose()
  return $bmp
}
$script:bolinhas = @{
  verde = Bolinha ([System.Drawing.Color]::FromArgb(18, 160, 80))
  amarela = Bolinha ([System.Drawing.Color]::FromArgb(230, 160, 20))
  vermelha = Bolinha ([System.Drawing.Color]::FromArgb(210, 50, 50))
}
$itemStatusBot = $menu.Items.Add('Bot: verificando...')
$itemStatusWa = $menu.Items.Add('WhatsApp: verificando...')
$itemStatusBot.Image = $script:bolinhas.amarela
$itemStatusWa.Image = $script:bolinhas.amarela
$itemStatusBot.add_Click({ Start-Process (Endereco-Painel) })
$itemStatusWa.add_Click({ Start-Process (Endereco-Painel) })
$menu.Items.Add('-') | Out-Null
function Mostrar-Status($estado) {
  if (-not $estado) {
    $itemStatusBot.Text = 'Bot: parado'; $itemStatusBot.Image = $script:bolinhas.vermelha
    $itemStatusWa.Text = 'WhatsApp: sem conexão'; $itemStatusWa.Image = $script:bolinhas.vermelha
    return
  }
  $b = $estado.bot.estado
  $itemStatusBot.Text = 'Bot: ' + @{ ligado = 'ligado'; pausado = 'pausado'; desligado = 'desligado' }[$b]
  $itemStatusBot.Image = $script:bolinhas[$(if ($b -eq 'ligado') { 'verde' } elseif ($b -eq 'pausado') { 'amarela' } else { 'vermelha' })]
  $w = $estado.whatsapp.estado
  $itemStatusWa.Text = 'WhatsApp: ' + @{ conectado = 'conectado'; conectando = 'conectando'; aguardando_leitura = 'esperando o QR Code'; desligado = 'desconectado' }[$w]
  $itemStatusWa.Image = $script:bolinhas[$(if ($w -eq 'conectado') { 'verde' } elseif ($w -eq 'desligado') { 'vermelha' } else { 'amarela' })]
}
$menu.add_Opening({
  $e = $null
  try { $e = Invoke-RestMethod -Uri ((Endereco-Painel) + '/api/estado') -TimeoutSec 1 } catch {}
  Mostrar-Status $e
})
$itemAbrir = $menu.Items.Add('Abrir painel')
$itemAbrir.Font = New-Object System.Drawing.Font($itemAbrir.Font, [System.Drawing.FontStyle]::Bold)
$itemAtualizar = $menu.Items.Add('Procurar atualizações')
$menu.Items.Add('-') | Out-Null
$itemEncerrar = $menu.Items.Add('Encerrar')
$script:icone.ContextMenuStrip = $menu

$itemAbrir.add_Click({ Start-Process (Endereco-Painel) })
$script:icone.add_MouseDoubleClick({ Start-Process (Endereco-Painel) })
$script:icone.add_BalloonTipClicked({ Start-Process (Endereco-Painel) })
$itemAtualizar.add_Click({ Procurar-Atualizacao $true })
$itemEncerrar.add_Click({
  $texto = "Deseja encerrar o PromoBotGT?`n`nO WhatsApp continua conectado. Para desconectar, use o painel."
  $resp = Perguntar-SimCancelar $texto
  if ($resp -ne 'Yes') { return }
  Parar-Bot $false
  Fechar
})

function Fechar {
  $script:relogio.Stop()
  $script:icone.Visible = $false
  $script:icone.Dispose()
  [System.Windows.Forms.Application]::Exit()
}

# ---------- Acompanha o bot: reinicio, erro e WhatsApp ----------
$script:ultimoWhats = $null
$script:contagem = 0
$script:relogio = New-Object System.Windows.Forms.Timer
$script:relogio.Interval = 1000
$script:relogio.add_Tick({
  if ($script:bot -and $script:bot.HasExited) {
    $codigo = $script:bot.ExitCode
    $script:bot = $null
    if ($script:parando) { return }               # parado por nos (atualizacao/encerrar)
    if ($codigo -eq 3) { if (Faltam-Dependencias) { Instalar-Dependencias }; if (Reabrir-SeMudou) { return }; Iniciar-Bot $false; return }   # pediu para reabrir (ex.: atualizou pelo painel)
    if ($codigo -eq 0) { Fechar; return }          # encerrado pelo painel
    if ($codigo -eq 4) { Fechar; return }          # ja estava aberto em outra janela: so abriu o painel
    $script:relogio.Stop()
    $r = Perguntar "O PromoBotGT parou por causa de um erro.`n`nQuer abrir o arquivo com os detalhes?" 'YesNo' 'Error'
    if ($r -eq 'Yes') { Start-Process notepad.exe $arquivoLog }
    Fechar
    return
  }
  # A cada 15 s: atualiza o status do menu e avisa se o WhatsApp cair.
  $script:contagem++
  if ($script:contagem % 15 -ne 0 -or -not $script:bot) { return }
  try {
    $estado = Invoke-RestMethod -Uri ((Endereco-Painel) + '/api/estado') -TimeoutSec 3
    Mostrar-Status $estado   # o status fica no menu (botão direito); ao passar o mouse, só o nome
    if ($script:ultimoWhats -eq 'conectado' -and $estado.whatsapp.estado -eq 'desligado') {
      Avisar 'O WhatsApp desconectou. Clique aqui para abrir o painel e conectar de novo.' 'Warning'
    }
    $script:ultimoWhats = $estado.whatsapp.estado
  } catch {}
})

# ---------- Comeco ----------
$script:icone.Visible = $true
# Primeira vez (ou faltando algo): prepara tudo escondido, com aviso no canto da tela.
if (Faltam-Dependencias) {
  Avisar 'Preparando o PromoBotGT pela primeira vez. Isso pode levar alguns minutos...'
  Instalar-Dependencias
  if (-not (Test-Path (Join-Path $raiz 'node_modules\baileys'))) {
    Perguntar "Não deu para instalar os arquivos do PromoBotGT.`n`nConfira a internet e abra o iniciar.bat para ver os detalhes." 'OK' 'Error' | Out-Null
    Fechar
    exit 1
  }
}
if (-not (Test-Path (Join-Path $raiz '.env')) -and (Test-Path (Join-Path $raiz '.env.example'))) {
  Copy-Item (Join-Path $raiz '.env.example') (Join-Path $raiz '.env')
}
if (-not $Inicio) { Procurar-Atualizacao $false }
Iniciar-Bot (-not $Inicio)
if (-not $Inicio) { Avisar 'O PromoBotGT está rodando aqui. Clique com o botão direito no ícone para ver as opções.' }
$script:relogio.Start()
[System.Windows.Forms.Application]::Run()
$trava.ReleaseMutex()
