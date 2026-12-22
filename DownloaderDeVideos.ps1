#Requires -Version 5.1
<#
    Downloader e Conversor de Vídeos.
    - Downloader: YouTube, X (Twitter), Instagram, TikTok e outros, via yt-dlp (https://github.com/yt-dlp/yt-dlp)
    - Conversor: MP4 -> MP3, via ffmpeg
    Interface gráfica em WPF. Abra com dois cliques em "Abrir Downloader.bat".
#>

# ------------------------------------------------------------------ Instância única
# Se o programa já estiver aberto, traz a janela existente para a frente e sai.
$NomeMutex     = 'Local\DownloaderDeVideos-InstanciaUnica'
$NomeEvento    = 'Local\DownloaderDeVideos-Mostrar'
$ArquivoJanela = Join-Path $env:TEMP 'DownloaderDeVideos\janela.txt'
$script:Mutex  = $null
if (-not $env:DOWNLOADER_TESTE) {
    $criado = $false
    $script:Mutex = New-Object System.Threading.Mutex($true, $NomeMutex, [ref]$criado)
    $dono = $criado
    if (-not $dono) {
        # Se a instância anterior fechou de forma inesperada, o mutex fica "abandonado" e pode ser assumido.
        try { $dono = $script:Mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $dono = $true }
    }
    if (-not $dono) {
        Add-Type -Namespace Win32 -Name Janela -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
'@
        try {
            $hwnd = [IntPtr][long](Get-Content -Path $ArquivoJanela -ErrorAction Stop | Select-Object -First 1)
            if ([Win32.Janela]::IsWindow($hwnd)) {
                if ([Win32.Janela]::IsIconic($hwnd)) { [void][Win32.Janela]::ShowWindow($hwnd, 9) }   # 9 = restaurar
                [void][Win32.Janela]::SetForegroundWindow($hwnd)
            }
        } catch {}
        try { [void][System.Threading.EventWaitHandle]::OpenExisting($NomeEvento).Set() } catch {}
        exit
    }
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -AssemblyName System.Windows.Forms   # só para o seletor de pasta

# ------------------------------------------------------------------ Caminhos
$AppDir      = $PSScriptRoot
$BinDir      = Join-Path $AppDir 'bin'
$YtDlp       = Join-Path $BinDir 'yt-dlp.exe'
$FFmpegLocal = Join-Path $BinDir 'ffmpeg.exe'
$TempDir     = Join-Path $env:TEMP 'DownloaderDeVideos'
$ConfigFile  = Join-Path $AppDir 'config.json'
New-Item -ItemType Directory -Force -Path $BinDir, $TempDir | Out-Null

$env:PYTHONIOENCODING = 'utf-8'   # saída do yt-dlp em UTF-8 (acentos corretos)

$UrlYtDlp  = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe'
$UrlFFmpeg = 'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip'

# Versão deste programa. Ao publicar uma atualização, aumente este número.
$Versao     = '1.3'
$ArquivoApp = Join-Path $AppDir 'DownloaderDeVideos.ps1'
# Onde ficam as atualizações (repositório público no GitHub).
$UrlAtualizacao = 'https://raw.githubusercontent.com/poxacaiq/downloader-de-videos/main'
if ($env:DOWNLOADER_URL_ATUALIZACAO) { $UrlAtualizacao = $env:DOWNLOADER_URL_ATUALIZACAO }   # só para testes

# ------------------------------------------------------------------ Config
$Config = @{
    Pasta = [Environment]::GetFolderPath('MyVideos'); Formato = 0; Cookies = 0
    Kbps = 1; MesmaPasta = $true; PastaConv = [Environment]::GetFolderPath('MyMusic'); Tema = 'Claro'
}
if (Test-Path $ConfigFile) {
    try {
        $c = Get-Content $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @($Config.Keys)) { if ($null -ne $c.$k -and "$($c.$k)" -ne '') { $Config[$k] = $c.$k } }
    } catch {}
}

function Test-FFmpeg {
    if (Test-Path $FFmpegLocal) { return $true }
    return [bool](Get-Command ffmpeg.exe -ErrorAction SilentlyContinue)
}
function Get-FFmpegExe {
    if (Test-Path $FFmpegLocal) { return $FFmpegLocal }
    $c = Get-Command ffmpeg.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    return $null
}

# ------------------------------------------------------------------ Interface (XAML)
$xamlTexto = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Downloader de Vídeos" Width="600" Height="380"
        WindowStartupLocation="CenterScreen" Background="{DynamicResource Fundo}"
        FontFamily="Segoe UI" FontSize="13" Foreground="{DynamicResource Texto}">
  <Window.Resources>
    <!-- Cores do tema. Estes são os valores do tema claro; Set-Tema substitui todos ao trocar de tema. -->
    <SolidColorBrush x:Key="Fundo" Color="#F3F4F8"/>
    <SolidColorBrush x:Key="Superficie" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="SuperficieHover" Color="#EEEFF4"/>
    <SolidColorBrush x:Key="CampoAlt" Color="#FAFAFC"/>
    <SolidColorBrush x:Key="Texto" Color="#1C1D22"/>
    <SolidColorBrush x:Key="Suave" Color="#6B6F7B"/>
    <SolidColorBrush x:Key="Dica" Color="#9A9EAA"/>
    <SolidColorBrush x:Key="Borda" Color="#E2E4EA"/>
    <SolidColorBrush x:Key="PilulaFundo" Color="#F3F4F8"/>
    <SolidColorBrush x:Key="PilulaHover" Color="#E8E9F0"/>
    <SolidColorBrush x:Key="Trilha" Color="#E7E8EE"/>
    <SolidColorBrush x:Key="Selecao" Color="#ECEDF3"/>
    <SolidColorBrush x:Key="SelecaoHover" Color="#F5F6F9"/>
    <SolidColorBrush x:Key="Rolagem" Color="#C9CBD3"/>
    <SolidColorBrush x:Key="XHover" Color="#FDE7E7"/>
    <SolidColorBrush x:Key="Ok" Color="#1E9E5A"/>
    <SolidColorBrush x:Key="Erro" Color="#D13B3B"/>
    <SolidColorBrush x:Key="Laranja" Color="#E8590C"/>
    <SolidColorBrush x:Key="ZonaBorda" Color="#C3C6D2"/>
    <SolidColorBrush x:Key="ZonaFundo" Color="#F8F8FC"/>
    <SolidColorBrush x:Key="ZonaFundoAtivo" Color="#FFF1E8"/>
    <SolidColorBrush x:Key="ChipX" Color="#111111"/>
    <!-- Cor de destaque: roxo no downloader; a tela do conversor redefine para laranja -->
    <SolidColorBrush x:Key="Destaque" Color="#5B4CF0"/>
    <SolidColorBrush x:Key="DestaqueHover" Color="#4636D6"/>
    <SolidColorBrush x:Key="DestaqueDesativado" Color="#B9B3F5"/>
    <SolidColorBrush x:Key="DestaqueFundo" Color="#F7F6FF"/>

    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource Superficie}"/>
      <Setter Property="CornerRadius" Value="14"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Borda}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="20"/>
      <Setter Property="Margin" Value="0,0,0,14"/>
    </Style>

    <Style x:Key="Rotulo" TargetType="TextBlock">
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Margin" Value="0,0,0,10"/>
    </Style>

    <Style x:Key="Botao" TargetType="Button">
      <Setter Property="Background" Value="{DynamicResource Superficie}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Borda}"/>
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="Padding" Value="14,7"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource SuperficieHover}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="b" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BotaoPrimario" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{DynamicResource Destaque}" CornerRadius="10" Padding="20,0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource DestaqueHover}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource DestaqueDesativado}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Opcao" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{DynamicResource Superficie}" BorderBrush="{DynamicResource Borda}" BorderThickness="2"
                    CornerRadius="16" Padding="18,22">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Destaque}"/>
                <Setter TargetName="b" Property="Background" Value="{DynamicResource DestaqueFundo}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Voltar" TargetType="Button" BasedOn="{StaticResource Botao}">
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="Margin" Value="0,0,14,0"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="ToolTip" Value="Voltar ao início"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Content" Value="&#xE72B;"/>
    </Style>

    <Style x:Key="BotaoTema" TargetType="Button" BasedOn="{StaticResource Botao}">
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
      <Setter Property="FontSize" Value="14"/>
    </Style>

    <Style x:Key="BotaoX" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="ToolTip" Value="Remover da lista"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Width="22" Height="22" CornerRadius="11" Background="Transparent">
              <TextBlock x:Name="t" Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="9" Foreground="{DynamicResource Dica}"
                         HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource XHover}"/>
                <Setter TargetName="t" Property="Foreground" Value="{DynamicResource Erro}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Pilula" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,10,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" CornerRadius="20" Padding="16,9" Background="{DynamicResource PilulaFundo}"
                    BorderBrush="{DynamicResource Borda}" BorderThickness="1">
              <ContentPresenter x:Name="c" TextElement.Foreground="{DynamicResource Texto}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource PilulaHover}"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource Destaque}"/>
                <Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Destaque}"/>
                <Setter TargetName="c" Property="TextElement.Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Campo" TargetType="TextBox">
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Background" Value="{DynamicResource Superficie}"/>
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="CaretBrush" Value="{DynamicResource Texto}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{DynamicResource Borda}" BorderThickness="1" CornerRadius="8">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Destaque}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="b" Property="Opacity" Value="0.5"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="10"/>
      <Setter Property="Foreground" Value="{DynamicResource Destaque}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" CornerRadius="5" Background="{DynamicResource Trilha}"/>
              <Border x:Name="PART_Indicator" CornerRadius="5" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="caixa" Width="18" Height="18" CornerRadius="5" BorderThickness="1.5" VerticalAlignment="Center"
                      BorderBrush="{DynamicResource Rolagem}" Background="{DynamicResource Superficie}">
                <TextBlock x:Name="marca" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="White"
                           HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="caixa" Property="BorderBrush" Value="{DynamicResource Destaque}"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="caixa" Property="Background" Value="{DynamicResource Destaque}"/>
                <Setter TargetName="caixa" Property="BorderBrush" Value="{DynamicResource Destaque}"/>
                <Setter TargetName="marca" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="ComboAlternador" TargetType="ToggleButton">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="b" Background="{DynamicResource Superficie}" BorderBrush="{DynamicResource Borda}" BorderThickness="1" CornerRadius="8">
              <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{DynamicResource Suave}"
                         HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Destaque}"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Destaque}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="MinHeight" Value="32"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Style="{StaticResource ComboAlternador}" Focusable="False" ClickMode="Press"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
              <ContentPresenter IsHitTestVisible="False" Margin="10,0,28,0" VerticalAlignment="Center"
                                Content="{TemplateBinding SelectionBoxItem}"
                                ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
              <Popup x:Name="PART_Popup" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade"
                     IsOpen="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <Border Background="{DynamicResource Superficie}" BorderBrush="{DynamicResource Borda}" BorderThickness="1"
                        CornerRadius="8" Margin="0,4,0,0" Padding="4"
                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                  <ScrollViewer MaxHeight="240" VerticalScrollBarVisibility="Auto">
                    <ItemsPresenter/>
                  </ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="b" Padding="8,6" CornerRadius="6" Background="Transparent">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource Selecao}"/>
              </Trigger>
              <Trigger Property="IsHighlighted" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource SuperficieHover}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ListBox">
      <Setter Property="Background" Value="{DynamicResource Superficie}"/>
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Borda}"/>
      <Setter Property="BorderThickness" Value="1"/>
    </Style>

    <Style TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="HorizontalContentAlignment"
              Value="{Binding HorizontalContentAlignment, RelativeSource={RelativeSource AncestorType=ItemsControl}}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="b" Padding="{TemplateBinding Padding}" CornerRadius="6" Background="Transparent">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource SelecaoHover}"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="b" Property="Background" Value="{DynamicResource Selecao}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="Expander">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Expander">
            <StackPanel>
              <ToggleButton Content="{TemplateBinding Header}" Foreground="{TemplateBinding Foreground}" Cursor="Hand"
                            HorizontalAlignment="Left" Focusable="False"
                            IsChecked="{Binding IsExpanded, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <StackPanel Orientation="Horizontal" Background="Transparent">
                      <TextBlock x:Name="seta" Text="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="10"
                                 VerticalAlignment="Center" Margin="0,0,8,0"/>
                      <ContentPresenter VerticalAlignment="Center"/>
                    </StackPanel>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsChecked" Value="True">
                        <Setter TargetName="seta" Property="Text" Value="&#xE70D;"/>
                      </Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter x:Name="corpo" Visibility="Collapsed"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsExpanded" Value="True">
                <Setter TargetName="corpo" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" Orientation="Vertical" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb">
                      <Border CornerRadius="4" Margin="2" Background="{DynamicResource Rolagem}"/>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="10"/>
          <Setter Property="MinHeight" Value="10"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Track x:Name="PART_Track" Orientation="Horizontal">
                  <Track.Thumb>
                    <Thumb>
                      <Thumb.Template>
                        <ControlTemplate TargetType="Thumb">
                          <Border CornerRadius="4" Margin="2" Background="{DynamicResource Rolagem}"/>
                        </ControlTemplate>
                      </Thumb.Template>
                    </Thumb>
                  </Track.Thumb>
                </Track>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{DynamicResource Superficie}"/>
      <Setter Property="Foreground" Value="{DynamicResource Texto}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Borda}"/>
    </Style>

    <Style x:Key="Chip" TargetType="Border">
      <Setter Property="CornerRadius" Value="10"/>
      <Setter Property="Padding" Value="9,2"/>
      <Setter Property="Margin" Value="0,0,6,0"/>
    </Style>
    <Style x:Key="ChipTexto" TargetType="TextBlock">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
  </Window.Resources>

  <Grid>

    <!-- ============================================================ TELA INICIAL -->
    <Grid x:Name="ViewInicio" Margin="28,22,28,28">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>
      <Grid Margin="0,0,0,18">
        <TextBlock Text="O que você quer fazer?" FontSize="20" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        <Button x:Name="BtnTemaInicio" Style="{StaticResource BotaoTema}" HorizontalAlignment="Right"/>
      </Grid>
      <UniformGrid Grid.Row="1" Columns="2">
        <Button x:Name="BtnIrDownloader" Style="{StaticResource Opcao}" Margin="0,0,8,0">
          <StackPanel>
            <Border Width="58" Height="58" CornerRadius="16" Background="#5B4CF0" HorizontalAlignment="Center">
              <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="24" Foreground="White"
                         HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <TextBlock Text="Downloader" FontSize="17" FontWeight="SemiBold" HorizontalAlignment="Center" Margin="0,14,0,4"/>
            <TextBlock Text="Baixar vídeos do YouTube, X, Instagram e TikTok" Foreground="{DynamicResource Suave}"
                       FontSize="12" TextWrapping="Wrap" TextAlignment="Center"/>
          </StackPanel>
        </Button>
        <Button x:Name="BtnIrConversor" Style="{StaticResource Opcao}" Margin="8,0,0,0">
          <Button.Resources>
            <SolidColorBrush x:Key="Destaque" Color="#E8590C"/>
            <SolidColorBrush x:Key="DestaqueFundo" Color="#FFF4EC"/>
          </Button.Resources>
          <StackPanel>
            <Border Width="58" Height="58" CornerRadius="16" Background="#E8590C" HorizontalAlignment="Center">
              <TextBlock Text="&#xE8D6;" FontFamily="Segoe MDL2 Assets" FontSize="24" Foreground="White"
                         HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <TextBlock Text="Conversor" FontSize="17" FontWeight="SemiBold" HorizontalAlignment="Center" Margin="0,14,0,4"/>
            <TextBlock Text="Transformar vídeos MP4 em áudio MP3" Foreground="{DynamicResource Suave}"
                       FontSize="12" TextWrapping="Wrap" TextAlignment="Center"/>
          </StackPanel>
        </Button>
      </UniformGrid>
    </Grid>

    <!-- ============================================================ DOWNLOADER -->
    <DockPanel x:Name="ViewDownloader" Margin="24,20,24,14" Visibility="Collapsed">

      <DockPanel DockPanel.Dock="Top" Margin="0,0,0,18">
        <Button x:Name="BtnTemaDl" DockPanel.Dock="Right" Style="{StaticResource BotaoTema}"/>
        <Button x:Name="BtnVoltarDl" Style="{StaticResource Voltar}"/>
        <Border Width="48" Height="48" CornerRadius="14" Background="#5B4CF0" Margin="0,0,14,0">
          <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="22" Foreground="White"
                     HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="Downloader de Vídeos" FontSize="22" FontWeight="Bold"/>
          <!-- Emblemas das redes suportadas (desenhados em vetor) -->
          <StackPanel Orientation="Horizontal" Margin="0,5,0,0">
            <!-- YouTube -->
            <Border Width="22" Height="22" CornerRadius="6" Background="#FF0033" Margin="0,0,6,0" ToolTip="YouTube">
              <Path Fill="White" Data="M 0,0 L 7,4.2 L 0,8.4 Z" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="1.5,0,0,0"/>
            </Border>
            <!-- X (Twitter) -->
            <Border Width="22" Height="22" CornerRadius="6" Background="{DynamicResource ChipX}" Margin="0,0,6,0" ToolTip="X (Twitter)">
              <Viewbox Width="11" Height="11">
                <Canvas Width="12" Height="12">
                  <Path Fill="White" Data="M 0.3,0.5 L 3.9,0.5 L 11.7,11.5 L 8.1,11.5 Z"/>
                  <Path Stroke="White" StrokeThickness="1.3" Data="M 10.9,0.5 L 1.2,11.5"/>
                </Canvas>
              </Viewbox>
            </Border>
            <!-- Instagram -->
            <Border Width="22" Height="22" CornerRadius="6" Margin="0,0,6,0" ToolTip="Instagram">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,1" EndPoint="1,0">
                  <GradientStop Color="#FEDA75" Offset="0"/>
                  <GradientStop Color="#FA7E1E" Offset="0.25"/>
                  <GradientStop Color="#D62976" Offset="0.55"/>
                  <GradientStop Color="#962FBF" Offset="0.8"/>
                  <GradientStop Color="#4F5BD5" Offset="1"/>
                </LinearGradientBrush>
              </Border.Background>
              <Canvas Width="13" Height="13">
                <Rectangle Width="13" Height="13" RadiusX="3.8" RadiusY="3.8" Stroke="White" StrokeThickness="1.5"/>
                <Ellipse Canvas.Left="3.6" Canvas.Top="3.6" Width="5.8" Height="5.8" Stroke="White" StrokeThickness="1.5"/>
                <Ellipse Canvas.Left="9.2" Canvas.Top="2.1" Width="1.7" Height="1.7" Fill="White"/>
              </Canvas>
            </Border>
            <!-- TikTok -->
            <Border Width="22" Height="22" CornerRadius="6" Background="{DynamicResource ChipX}" Margin="0,0,6,0" ToolTip="TikTok">
              <Viewbox Width="12" Height="13">
                <Grid>
                  <Path Fill="#25F4EE" Margin="0,0,1.2,1.2" Data="M 7,1 L 9.2,1 C 9.2,2.9 10.5,4.2 12.3,4.3 L 12.3,6.5 C 11,6.5 10,6.1 9.2,5.5 L 9.2,10.2 C 9.2,12.6 7.3,14.5 5,14.5 C 2.7,14.5 0.8,12.6 0.8,10.3 C 0.8,8 2.7,6.1 5,6.1 L 5.6,6.1 L 5.6,8.4 C 5.4,8.3 5.2,8.3 5,8.3 C 3.9,8.3 3,9.2 3,10.3 C 3,11.4 3.9,12.3 5,12.3 C 6.1,12.3 7,11.4 7,10.2 Z"/>
                  <Path Fill="#FE2C55" Margin="1.2,1.2,0,0" Data="M 7,1 L 9.2,1 C 9.2,2.9 10.5,4.2 12.3,4.3 L 12.3,6.5 C 11,6.5 10,6.1 9.2,5.5 L 9.2,10.2 C 9.2,12.6 7.3,14.5 5,14.5 C 2.7,14.5 0.8,12.6 0.8,10.3 C 0.8,8 2.7,6.1 5,6.1 L 5.6,6.1 L 5.6,8.4 C 5.4,8.3 5.2,8.3 5,8.3 C 3.9,8.3 3,9.2 3,10.3 C 3,11.4 3.9,12.3 5,12.3 C 6.1,12.3 7,11.4 7,10.2 Z"/>
                  <Path Fill="White" Margin="0.6,0.6,0.6,0.6" Data="M 7,1 L 9.2,1 C 9.2,2.9 10.5,4.2 12.3,4.3 L 12.3,6.5 C 11,6.5 10,6.1 9.2,5.5 L 9.2,10.2 C 9.2,12.6 7.3,14.5 5,14.5 C 2.7,14.5 0.8,12.6 0.8,10.3 C 0.8,8 2.7,6.1 5,6.1 L 5.6,6.1 L 5.6,8.4 C 5.4,8.3 5.2,8.3 5,8.3 C 3.9,8.3 3,9.2 3,10.3 C 3,11.4 3.9,12.3 5,12.3 C 6.1,12.3 7,11.4 7,10.2 Z"/>
                </Grid>
              </Viewbox>
            </Border>
            <Border Style="{StaticResource Chip}" Background="#9A9EAA" VerticalAlignment="Center"
                    ToolTip="Funciona com mais de 1000 sites de vídeo">
              <TextBlock Style="{StaticResource ChipTexto}" Text="+1000 sites"/>
            </Border>
          </StackPanel>
        </StackPanel>
      </DockPanel>

      <!-- Rodapé: só um ícone discreto no canto para atualizar o yt-dlp (e "Instalar ffmpeg" se faltar) -->
      <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,4,0,0">
        <Button x:Name="BtnFFmpeg" Style="{StaticResource Botao}" Content="Instalar ffmpeg" Margin="0,0,8,0"/>
        <Button x:Name="BtnAtualizar" Style="{StaticResource BotaoTema}" Content="&#xE72C;" ToolTip="Atualizar yt-dlp"/>
      </StackPanel>

      <ScrollViewer VerticalScrollBarVisibility="Auto">
        <StackPanel>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <DockPanel Margin="0,0,0,10">
                <Button x:Name="BtnLimpar" DockPanel.Dock="Right" Style="{StaticResource Botao}" Content="Limpar" Margin="8,0,0,0"/>
                <Button x:Name="BtnColar" DockPanel.Dock="Right" Style="{StaticResource Botao}">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Text="&#xE77F;" FontFamily="Segoe MDL2 Assets" Margin="0,0,8,0" VerticalAlignment="Center"/>
                    <TextBlock Text="Colar"/>
                  </StackPanel>
                </Button>
                <TextBlock Text="1. Links dos vídeos" Style="{StaticResource Rotulo}" Margin="0" VerticalAlignment="Center"/>
              </DockPanel>
              <Grid>
                <TextBox x:Name="TxtUrls" Style="{StaticResource Campo}" Height="120" AcceptsReturn="True"
                         VerticalContentAlignment="Top" TextWrapping="NoWrap"
                         VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
                <TextBlock x:Name="Placeholder" Text="Cole aqui os links dos vídeos (um por linha)"
                           Foreground="{DynamicResource Dica}" Margin="23,18,0,0" IsHitTestVisible="False"/>
              </Grid>
              <TextBlock x:Name="TxtResumo" Foreground="{DynamicResource Suave}" Margin="2,8,0,0" FontSize="12" Text="Nenhum link ainda."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="2. Formato" Style="{StaticResource Rotulo}"/>
              <WrapPanel>
                <RadioButton x:Name="OptMp4" GroupName="fmt" Style="{StaticResource Pilula}" Content="Vídeo MP4 · até 1080p"/>
                <RadioButton x:Name="OptMax" GroupName="fmt" Style="{StaticResource Pilula}" Content="Vídeo · qualidade máxima"/>
                <RadioButton x:Name="OptMp3" GroupName="fmt" Style="{StaticResource Pilula}" Content="Apenas áudio · MP3"/>
              </WrapPanel>

              <TextBlock Text="3. Salvar em" Style="{StaticResource Rotulo}" Margin="0,10,0,10"/>
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBox x:Name="TxtPasta" Style="{StaticResource Campo}"/>
                <Button x:Name="BtnPasta" Grid.Column="1" Style="{StaticResource Botao}" Content="Procurar..." Margin="8,0,0,0"/>
                <Button x:Name="BtnAbrir" Grid.Column="2" Style="{StaticResource Botao}" Content="Abrir pasta" Margin="8,0,0,0"/>
              </Grid>

              <WrapPanel Margin="0,16,0,0">
                <StackPanel Orientation="Horizontal" Margin="0,0,28,6">
                  <TextBlock Text="Login pelo navegador:" VerticalAlignment="Center" Foreground="{DynamicResource Suave}" Margin="0,0,8,0"
                             ToolTip="Para Instagram/X que pedem login: usa os cookies do navegador onde você já está logado. Firefox funciona melhor."/>
                  <ComboBox x:Name="CbCookies" Width="130" VerticalContentAlignment="Center" Padding="8,5"/>
                </StackPanel>
                <CheckBox x:Name="ChkPlaylist" Content="Baixar playlist inteira" VerticalAlignment="Center" Margin="0,0,0,6"
                          ToolTip="Desmarcado: baixa só o vídeo do link, mesmo que ele esteja numa playlist."/>
              </WrapPanel>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <DockPanel>
                <Button x:Name="BtnCancelar" DockPanel.Dock="Right" Style="{StaticResource Botao}" Content="Cancelar"
                        IsEnabled="False" Margin="10,0,0,0" Padding="22,0"/>
                <Button x:Name="BtnBaixar" Style="{StaticResource BotaoPrimario}" Height="48">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="16" Margin="0,0,10,0" VerticalAlignment="Center"/>
                    <TextBlock x:Name="TxtBotaoBaixar" Text="Baixar" FontSize="15" FontWeight="SemiBold"/>
                  </StackPanel>
                </Button>
              </DockPanel>
              <ProgressBar x:Name="Barra" Margin="0,18,0,0" Maximum="100"/>
              <DockPanel Margin="0,8,0,0">
                <TextBlock x:Name="TxtDetalhe" DockPanel.Dock="Right" Foreground="{DynamicResource Suave}" FontSize="12" Margin="12,0,0,0"/>
                <TextBlock x:Name="TxtStatus" Text="Pronto para baixar." TextTrimming="CharacterEllipsis"/>
              </DockPanel>
              <Expander x:Name="ExpLog" Header="Detalhes técnicos" Margin="0,14,0,0" Foreground="{DynamicResource Suave}">
                <TextBox x:Name="TxtLog" Style="{StaticResource Campo}" IsReadOnly="True" Height="170" FontFamily="Consolas" FontSize="12"
                         Margin="0,8,0,0" VerticalContentAlignment="Top" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap"
                         Background="{DynamicResource CampoAlt}" Padding="6"/>
              </Expander>
            </StackPanel>
          </Border>

          <Border x:Name="CardConcluidos" Style="{StaticResource Card}" Visibility="Collapsed">
            <StackPanel>
              <DockPanel Margin="0,0,0,10">
                <Button x:Name="BtnMostrar" DockPanel.Dock="Right" Style="{StaticResource Botao}" Content="Mostrar na pasta"/>
                <TextBlock Text="Concluídos" Style="{StaticResource Rotulo}" Margin="0" VerticalAlignment="Center"/>
              </DockPanel>
              <TextBlock Text="Dê dois cliques num arquivo para abrir." Foreground="{DynamicResource Suave}" FontSize="12" Margin="0,0,0,8"/>
              <ListBox x:Name="LstConcluidos" MaxHeight="180" Padding="4"/>
            </StackPanel>
          </Border>

        </StackPanel>
      </ScrollViewer>
    </DockPanel>

    <!-- ============================================================ CONVERSOR -->
    <DockPanel x:Name="ViewConversor" Margin="24,20,24,14" Visibility="Collapsed">
      <DockPanel.Resources>
        <SolidColorBrush x:Key="Destaque" Color="#E8590C"/>
        <SolidColorBrush x:Key="DestaqueHover" Color="#C94A08"/>
        <SolidColorBrush x:Key="DestaqueDesativado" Color="#F5BE9F"/>
      </DockPanel.Resources>

      <DockPanel DockPanel.Dock="Top" Margin="0,0,0,18">
        <Button x:Name="BtnTemaConv" DockPanel.Dock="Right" Style="{StaticResource BotaoTema}"/>
        <Button x:Name="BtnVoltarConv" Style="{StaticResource Voltar}"/>
        <Border Width="48" Height="48" CornerRadius="14" Background="#E8590C" Margin="0,0,14,0">
          <TextBlock Text="&#xE8D6;" FontFamily="Segoe MDL2 Assets" FontSize="22" Foreground="White"
                     HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="Conversor de Vídeos" FontSize="22" FontWeight="Bold"/>
          <StackPanel Orientation="Horizontal" Margin="0,5,0,0">
            <Border Style="{StaticResource Chip}" Background="#E8590C"><TextBlock Style="{StaticResource ChipTexto}" Text="MP4 → MP3"/></Border>
            <Border Style="{StaticResource Chip}" Background="#9A9EAA"><TextBlock Style="{StaticResource ChipTexto}" Text="mais formatos em breve"/></Border>
          </StackPanel>
        </StackPanel>
      </DockPanel>

      <!-- Rodapé: vazio quando o ffmpeg está instalado; senão, só o botão de instalar no canto -->
      <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,4,0,0">
        <Button x:Name="BtnFFmpegConv" Style="{StaticResource Botao}" Content="Instalar ffmpeg"
                ToolTip="O ffmpeg é necessário para converter"/>
      </StackPanel>

      <ScrollViewer VerticalScrollBarVisibility="Auto">
        <StackPanel>

          <Border Style="{StaticResource Card}">
            <Grid x:Name="ZonaSoltar" AllowDrop="True" Height="180" Cursor="Hand">
              <Rectangle x:Name="ZonaBorda" RadiusX="12" RadiusY="12" Stroke="{DynamicResource ZonaBorda}" StrokeThickness="2"
                         StrokeDashArray="6 4" Fill="{DynamicResource ZonaFundo}"/>
              <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" IsHitTestVisible="False">
                <TextBlock Text="&#xE898;" FontFamily="Segoe MDL2 Assets" FontSize="34" Foreground="{DynamicResource Destaque}" HorizontalAlignment="Center"/>
                <TextBlock x:Name="TxtZona" Text="Arraste seus vídeos MP4 para cá" FontSize="16" FontWeight="SemiBold"
                           HorizontalAlignment="Center" Margin="0,12,0,4"/>
                <TextBlock Text="ou clique para escolher os arquivos" Foreground="{DynamicResource Suave}" HorizontalAlignment="Center"/>
              </StackPanel>
            </Grid>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Qualidade do MP3" Style="{StaticResource Rotulo}"/>
              <WrapPanel>
                <RadioButton x:Name="Opt128" GroupName="kbps" Style="{StaticResource Pilula}" Content="128 kbps · menor"/>
                <RadioButton x:Name="Opt192" GroupName="kbps" Style="{StaticResource Pilula}" Content="192 kbps · recomendado"/>
                <RadioButton x:Name="Opt320" GroupName="kbps" Style="{StaticResource Pilula}" Content="320 kbps · máxima"/>
              </WrapPanel>

              <TextBlock Text="Salvar em" Style="{StaticResource Rotulo}" Margin="0,10,0,10"/>
              <CheckBox x:Name="ChkMesmaPasta" Content="Na mesma pasta do vídeo" Margin="0,0,0,10"/>
              <Grid x:Name="GridPastaConv">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBox x:Name="TxtPastaConv" Style="{StaticResource Campo}"/>
                <Button x:Name="BtnPastaConv" Grid.Column="1" Style="{StaticResource Botao}" Content="Procurar..." Margin="8,0,0,0"/>
              </Grid>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <DockPanel Margin="0,0,0,10">
                <Button x:Name="BtnLimparConv" DockPanel.Dock="Right" Style="{StaticResource Botao}" Content="Limpar lista" Margin="8,0,0,0"/>
                <Button x:Name="BtnMostrarConv" DockPanel.Dock="Right" Style="{StaticResource Botao}" Content="Mostrar na pasta"/>
                <TextBlock Text="Arquivos" Style="{StaticResource Rotulo}" Margin="0" VerticalAlignment="Center"/>
              </DockPanel>
              <TextBlock x:Name="TxtFilaVazia" Text="Nenhum arquivo ainda. Arraste vídeos MP4 para a área acima."
                         Foreground="{DynamicResource Suave}" FontSize="12" Margin="0,0,0,4"/>
              <ListBox x:Name="LstFila" MaxHeight="220" Padding="4" AllowDrop="True"
                       HorizontalContentAlignment="Stretch" Visibility="Collapsed"
                       ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>

              <DockPanel Margin="0,16,0,0">
                <Button x:Name="BtnCancelarConv" DockPanel.Dock="Right" Style="{StaticResource Botao}" Content="Cancelar"
                        IsEnabled="False" Margin="10,0,0,0" Padding="22,0"/>
                <Button x:Name="BtnConverter" Style="{StaticResource BotaoPrimario}" Height="48">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Text="&#xE8AB;" FontFamily="Segoe MDL2 Assets" FontSize="16" Margin="0,0,10,0" VerticalAlignment="Center"/>
                    <TextBlock x:Name="TxtBotaoConverter" Text="Converter para MP3" FontSize="15" FontWeight="SemiBold"/>
                  </StackPanel>
                </Button>
              </DockPanel>
              <ProgressBar x:Name="BarraConv" Margin="0,18,0,0" Maximum="100"/>
              <DockPanel Margin="0,8,0,0">
                <TextBlock x:Name="TxtDetalheConv" DockPanel.Dock="Right" Foreground="{DynamicResource Suave}" FontSize="12" Margin="12,0,0,0"/>
                <TextBlock x:Name="TxtStatusConv" Text="Adicione vídeos para começar." TextTrimming="CharacterEllipsis"/>
              </DockPanel>
            </StackPanel>
          </Border>

        </StackPanel>
      </ScrollViewer>
    </DockPanel>

  </Grid>
</Window>
'@

[xml]$xaml = $xamlTexto
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))

# Ícone da janela e da barra de tarefas (o WPF escolhe o tamanho certo dentro do .ico).
$IconeArquivo = Join-Path $AppDir 'icone.ico'
if (Test-Path $IconeArquivo) {
    try { $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]$IconeArquivo) } catch {}
}

$ui = @{}
foreach ($n in $xaml.SelectNodes("//*[@*[local-name()='Name']]")) {
    $nome = $n.Attributes | Where-Object { $_.LocalName -eq 'Name' } | Select-Object -First 1 -ExpandProperty Value
    $obj = $win.FindName($nome)
    if ($obj) { $ui[$nome] = $obj }
}

# ------------------------------------------------------------------ Temas (claro / escuro)
# Cada chave é um recurso de cor usado na interface com DynamicResource; trocar o valor atualiza a tela na hora.
# ConvDesativado e ConvFundo são as variações laranja usadas só no conversor.
$Temas = @{
    Claro = @{
        Fundo = '#F3F4F8'; Superficie = '#FFFFFF'; SuperficieHover = '#EEEFF4'; CampoAlt = '#FAFAFC'
        Texto = '#1C1D22'; Suave = '#6B6F7B'; Dica = '#9A9EAA'; Borda = '#E2E4EA'
        PilulaFundo = '#F3F4F8'; PilulaHover = '#E8E9F0'; Trilha = '#E7E8EE'
        Selecao = '#ECEDF3'; SelecaoHover = '#F5F6F9'; Rolagem = '#C9CBD3'; XHover = '#FDE7E7'
        Ok = '#1E9E5A'; Erro = '#D13B3B'; Laranja = '#E8590C'
        ZonaBorda = '#C3C6D2'; ZonaFundo = '#F8F8FC'; ZonaFundoAtivo = '#FFF1E8'; ChipX = '#111111'
        Destaque = '#5B4CF0'; DestaqueHover = '#4636D6'; DestaqueDesativado = '#B9B3F5'; DestaqueFundo = '#F7F6FF'
        ConvDesativado = '#F5BE9F'; ConvFundo = '#FFF4EC'
    }
    Escuro = @{
        Fundo = '#141519'; Superficie = '#1F2026'; SuperficieHover = '#2A2C34'; CampoAlt = '#18191E'
        Texto = '#E9EAEE'; Suave = '#9EA2AE'; Dica = '#6C707C'; Borda = '#30333C'
        PilulaFundo = '#26282F'; PilulaHover = '#31343D'; Trilha = '#30333C'
        Selecao = '#2F3242'; SelecaoHover = '#272930'; Rolagem = '#474B57'; XHover = '#4A2328'
        Ok = '#3DC47E'; Erro = '#F26B6B'; Laranja = '#E8590C'
        ZonaBorda = '#474B57'; ZonaFundo = '#1A1B20'; ZonaFundoAtivo = '#3A2316'; ChipX = '#3A3D47'
        Destaque = '#5B4CF0'; DestaqueHover = '#6E60F7'; DestaqueDesativado = '#3A3470'; DestaqueFundo = '#24213F'
        ConvDesativado = '#6A3517'; ConvFundo = '#2F2119'
    }
}
$script:Tema = 'Claro'

function New-Pincel([string]$hex) {
    $p = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($hex))
    $p.Freeze()
    return $p
}

# Liga uma propriedade de um elemento a um recurso de cor (acompanha a troca de tema).
function Set-Cor($elemento, $propriedade, [string]$chave) { $elemento.SetResourceReference($propriedade, $chave) }

# Deixa a barra de título do Windows escura ou clara, acompanhando o tema.
function Set-BarraTitulo([bool]$escura) {
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($win)).Handle
    if ($hwnd -eq [IntPtr]::Zero) { return }
    if (-not $escura -and -not $script:BarraTituloMexida) { return }   # evita trabalho à toa no tema claro
    if (-not ('Win32.Dwm' -as [type])) {
        Add-Type -Namespace Win32 -Name Dwm -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int atributo, ref int valor, int tamanho);
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
'@
    }
    $v = [int]$escura
    [void][Win32.Dwm]::DwmSetWindowAttribute($hwnd, 20, [ref]$v, 4)   # Windows 10 20H1+ e Windows 11
    [void][Win32.Dwm]::DwmSetWindowAttribute($hwnd, 19, [ref]$v, 4)   # versões mais antigas do Windows 10
    if ($win.IsActive) {   # força o Windows a redesenhar a barra de título
        [void][Win32.Dwm]::SendMessage($hwnd, 0x86, [IntPtr]::Zero, [IntPtr]::Zero)
        [void][Win32.Dwm]::SendMessage($hwnd, 0x86, [IntPtr]1, [IntPtr]::Zero)
    }
    $script:BarraTituloMexida = $true
}

function Set-Tema([string]$nome) {
    if (-not $Temas.ContainsKey($nome)) { $nome = 'Claro' }
    $paleta = $Temas[$nome]
    foreach ($k in $paleta.Keys) {
        # O cast evita que o PowerShell guarde o pincel "embrulhado" (PSObject), que o WPF não aceita.
        [System.Windows.Media.SolidColorBrush]$pincel = New-Pincel $paleta[$k]
        switch ($k) {
            'ConvDesativado' { $ui.ViewConversor.Resources['DestaqueDesativado'] = $pincel }
            'ConvFundo'      { $ui.BtnIrConversor.Resources['DestaqueFundo'] = $pincel }
            default          { $win.Resources[$k] = $pincel }
        }
    }
    $script:Tema = $nome
    $escuro = $nome -eq 'Escuro'
    foreach ($b in @($ui.BtnTemaInicio, $ui.BtnTemaDl, $ui.BtnTemaConv)) {
        $b.Content = if ($escuro) { [string][char]0xE706 } else { [string][char]0xE708 }   # sol / lua
        $b.ToolTip = if ($escuro) { 'Mudar para o tema claro' } else { 'Mudar para o tema escuro' }
    }
    Set-BarraTitulo $escuro
}

# Valores iniciais
$opcoesCookies = @('Nenhum', 'firefox', 'edge', 'chrome', 'brave', 'opera')
foreach ($o in $opcoesCookies) { [void]$ui.CbCookies.Items.Add($o) }
$ui.CbCookies.SelectedIndex = [Math]::Min([Math]::Max([int]$Config.Cookies, 0), $opcoesCookies.Count - 1)
$radios = @($ui.OptMp4, $ui.OptMax, $ui.OptMp3)
$radios[[Math]::Min([Math]::Max([int]$Config.Formato, 0), 2)].IsChecked = $true
$ui.TxtPasta.Text = $Config.Pasta

$radiosKbps = @($ui.Opt128, $ui.Opt192, $ui.Opt320)
$valoresKbps = @(128, 192, 320)
$radiosKbps[[Math]::Min([Math]::Max([int]$Config.Kbps, 0), 2)].IsChecked = $true
$ui.ChkMesmaPasta.IsChecked = [bool]$Config.MesmaPasta
$ui.TxtPastaConv.Text = $Config.PastaConv
$ui.GridPastaConv.IsEnabled = -not $ui.ChkMesmaPasta.IsChecked

function Get-IndiceMarcado($lista) { for ($i = 0; $i -lt $lista.Count; $i++) { if ($lista[$i].IsChecked) { return $i } }; return 0 }

# ------------------------------------------------------------------ Navegação entre telas
$script:PerguntouYtDlp  = $false
$script:PerguntouFFmpeg = $false

function Show-Tela([string]$tela) {
    $ui.ViewInicio.Visibility     = 'Collapsed'
    $ui.ViewDownloader.Visibility = 'Collapsed'
    $ui.ViewConversor.Visibility  = 'Collapsed'
    $win.WindowState = 'Normal'
    switch ($tela) {
        'Inicio'     { $w = 600; $h = 380; $win.Title = 'Downloader e Conversor de Vídeos'; $win.ResizeMode = 'CanMinimize'; $min = @(0, 0) }
        'Downloader' { $w = 880; $h = 820; $win.Title = 'Downloader de Vídeos'; $win.ResizeMode = 'CanResize'; $min = @(720, 560) }
        'Conversor'  { $w = 820; $h = 800; $win.Title = 'Conversor de Vídeos'; $win.ResizeMode = 'CanResize'; $min = @(660, 560) }
    }
    $ui["View$tela"].Visibility = 'Visible'
    $area = [System.Windows.SystemParameters]::WorkArea
    $h = [Math]::Min($h, $area.Height - 20)
    $win.MinWidth = 0; $win.MinHeight = 0
    $win.Width = $w; $win.Height = $h
    $win.MinWidth = $min[0]; $win.MinHeight = [Math]::Min($min[1], $h)
    $win.Left = $area.Left + ($area.Width - $w) / 2
    $win.Top  = $area.Top + ($area.Height - $h) / 2
    Update-Ferramentas

    if ($tela -eq 'Downloader' -and -not $script:PerguntouYtDlp -and -not (Test-Path $YtDlp) -and -not $script:Tarefa) {
        $script:PerguntouYtDlp = $true
        $r = [System.Windows.MessageBox]::Show(
            "Primeira vez no Downloader: é preciso baixar o yt-dlp (~18 MB) do GitHub oficial.`n`nBaixar agora?",
            'Downloader de Vídeos', 'YesNo', 'Question')
        if ($r -eq 'Yes') { Install-YtDlp } else { Set-Status 'yt-dlp não instalado: clique em "Instalar yt-dlp" no rodapé.' }
    }
    if ($tela -eq 'Conversor' -and -not $script:PerguntouFFmpeg -and -not (Test-FFmpeg) -and -not $script:Tarefa) {
        $script:PerguntouFFmpeg = $true
        $r = [System.Windows.MessageBox]::Show(
            "Para converter é preciso o ffmpeg (~200 MB, do GitHub oficial do yt-dlp).`n`nBaixar agora?",
            'Conversor de Vídeos', 'YesNo', 'Question')
        if ($r -eq 'Yes') { Install-FFmpeg }
    }
}

# ------------------------------------------------------------------ Utilidades de interface
function Write-Log([string]$linha) {
    if ($ui.TxtLog.Text.Length -gt 200000) { $ui.TxtLog.Text = $ui.TxtLog.Text.Substring(100000) }
    $ui.TxtLog.AppendText($linha + "`r`n")
    $ui.TxtLog.ScrollToEnd()
}

# Mostra o status na tela certa.
# $Tela: 'Downloader', 'Conversor' ou 'Ambas' (avisos de instalação aparecem nas duas telas).
function Set-Status([string]$texto, [string]$detalhe = '', [string]$Tela = 'Ambas') {
    if ($Tela -ne 'Conversor')  { $ui.TxtStatus.Text = $texto;  $ui.TxtDetalhe.Text = $detalhe }
    if ($Tela -ne 'Downloader') { $ui.TxtStatusConv.Text = $texto; $ui.TxtDetalheConv.Text = $detalhe }
}

# Barra do downloader: roxa enquanto baixa, verde quando termina tudo certo.
# O verde dura 3 s; depois a barra volta ao normal (vazia e roxa).
$script:TimerBarraDl = New-Object System.Windows.Threading.DispatcherTimer
$script:TimerBarraDl.Interval = [TimeSpan]::FromSeconds(3)
$script:TimerBarraDl.Add_Tick({ $script:TimerBarraDl.Stop(); Set-BarraDl 0 })
function Set-BarraDl([double]$valor, [bool]$concluida = $false) {
    $script:TimerBarraDl.Stop()
    $ui.Barra.Value = $valor
    Set-Cor $ui.Barra ([System.Windows.Controls.Control]::ForegroundProperty) $(if ($concluida) { 'Ok' } else { 'Destaque' })
    if ($concluida) { $script:TimerBarraDl.Start() }
}

# Barra do conversor: laranja enquanto converte, verde quando termina tudo certo.
# O verde dura 3 s; depois a barra volta ao normal (vazia e laranja).
$script:TimerBarraConv = New-Object System.Windows.Threading.DispatcherTimer
$script:TimerBarraConv.Interval = [TimeSpan]::FromSeconds(3)
$script:TimerBarraConv.Add_Tick({ $script:TimerBarraConv.Stop(); Set-BarraConv 0 })
function Set-BarraConv([double]$valor, [bool]$concluida = $false) {
    $script:TimerBarraConv.Stop()
    $ui.BarraConv.Value = $valor
    Set-Cor $ui.BarraConv ([System.Windows.Controls.Control]::ForegroundProperty) $(if ($concluida) { 'Ok' } else { 'Destaque' })
    if ($concluida) { $script:TimerBarraConv.Start() }
}

function Update-Ferramentas {
    $temYt = Test-Path $YtDlp
    $temFF = Test-FFmpeg
    $ocupado = $null -ne $script:Tarefa
    foreach ($b in @($ui.BtnFFmpeg, $ui.BtnFFmpegConv)) {
        $b.Visibility = if ($temFF) { 'Collapsed' } else { 'Visible' }
        $b.IsEnabled = -not $ocupado
    }
    # Ícone de atualizar (E72C) ou de baixar (E896) quando o yt-dlp ainda não está instalado.
    $ui.BtnAtualizar.Content = if ($temYt) { [string][char]0xE72C } else { [string][char]0xE896 }
    $ui.BtnAtualizar.ToolTip = if ($temYt) { 'Atualizar yt-dlp' } else { 'Instalar yt-dlp' }
}

function Set-Ocupado([bool]$ocupado, [string]$tipo = '') {
    $ui.BtnBaixar.IsEnabled       = -not $ocupado
    $ui.BtnAtualizar.IsEnabled    = -not $ocupado
    $ui.BtnCancelar.IsEnabled     = $ocupado
    $ui.BtnConverter.IsEnabled    = -not $ocupado
    $ui.BtnCancelarConv.IsEnabled = $ocupado
    $ui.BtnLimparConv.IsEnabled   = -not $ocupado
    $ui.BtnVoltarDl.IsEnabled     = -not $ocupado
    $ui.BtnVoltarConv.IsEnabled   = -not $ocupado
    $ui.TxtBotaoBaixar.Text    = if ($ocupado -and $tipo -eq 'download') { 'Baixando...' } elseif ($ocupado) { 'Aguarde...' } else { 'Baixar' }
    $ui.TxtBotaoConverter.Text = if ($ocupado -and $tipo -eq 'conversao') { 'Convertendo...' } elseif ($ocupado) { 'Aguarde...' } else { 'Converter para MP3' }
    Update-Ferramentas
}

function Get-Urls {
    @($ui.TxtUrls.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^https?://\S+$' })
}

function Update-Resumo {
    $ui.Placeholder.Visibility = if ($ui.TxtUrls.Text.Length -eq 0) { 'Visible' } else { 'Collapsed' }
    $urls = Get-Urls
    if ($urls.Count -eq 0) { $ui.TxtResumo.Text = 'Nenhum link ainda.'; return }
    $cont = [ordered]@{}
    foreach ($u in $urls) {
        $site = switch -Regex ($u) {
            'youtube\.com|youtu\.be' { 'YouTube'; break }
            '(twitter|x)\.com/'      { 'X'; break }
            'instagram\.com'         { 'Instagram'; break }
            'tiktok\.com'            { 'TikTok'; break }
            default                  { 'outro site' }
        }
        $cont[$site] = 1 + [int]$cont[$site]
    }
    $partes = foreach ($k in $cont.Keys) { "$($cont[$k]) $k" }
    $ui.TxtResumo.Text = ('{0} link(s) pronto(s): {1}' -f $urls.Count, ($partes -join ', '))
}

function Select-Pasta([string]$atual, [string]$descricao) {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $descricao
    if ($atual -and (Test-Path $atual)) { $dlg.SelectedPath = $atual }
    if ($dlg.ShowDialog() -eq 'OK') { return $dlg.SelectedPath }
    return $null
}

# ------------------------------------------------------------------ Processos em segundo plano
# Cada tarefa roda num processo separado com a saída indo para arquivos;
# um timer lê esses arquivos para atualizar a tela sem travar a janela.
$script:Tarefa = $null
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(250)

# Tratamento padrão das linhas: saída do yt-dlp e dos instaladores.
function Show-Linha([string]$linha) {
    if ([string]::IsNullOrWhiteSpace($linha) -or $linha.StartsWith('#< CLIXML') -or $linha.StartsWith('<Objs')) { return }
    if ($linha -match '^\[download\]\s+([\d\.]+)%(.*)$') {
        $pct = [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture)
        $resto = $Matches[2]
        $det = "$($Matches[1])%"
        if ($resto -match 'of\s+~?\s*(\S+)')  { $det += " de $($Matches[1])" }
        if ($resto -match 'at\s+(\S+/s)')     { $det += "  ·  $($Matches[1])" }
        if ($resto -match 'ETA\s+(\d[\d:]*)') { $det += "  ·  faltam $($Matches[1])" }
        if ($resto -match ' de (.+)$')        { $det += " de $($Matches[1])" }   # instalação do yt-dlp/ffmpeg
        $v = [Math]::Min([double]100, [Math]::Max([double]0, $pct))
        Set-BarraDl $v; $ui.TxtDetalhe.Text = $det
        # Progresso de download fica só no Downloader; instalações aparecem nas duas telas.
        if (-not ($script:Tarefa -and $script:Tarefa.Tipo -eq 'download')) { Set-BarraConv $v; $ui.TxtDetalheConv.Text = $det }
        return
    }
    if ($linha -match '^\[download\] Destination: (.+)$') {
        $nome = [IO.Path]::GetFileName($Matches[1]) -replace '\.f\d+(?=\.\w+$)', ''
        $ui.TxtStatus.Text = "Baixando: $nome"
    } elseif ($linha -match '^\[download\] Downloading item (\d+) of (\d+)') {
        $ui.TxtStatus.Text = "Item $($Matches[1]) de $($Matches[2])"
    } elseif ($linha -match '^\[(Merger|ExtractAudio|VideoConvertor|FixupM3u8)\]') {
        $ui.TxtStatus.Text = 'Finalizando o arquivo...'
    } elseif ($linha -match '^ERROR:') {
        $ui.ExpLog.IsExpanded = $true
    }
    Write-Log $linha
}

function Read-NovasLinhas($arq, [scriptblock]$AoLinha, [switch]$Final) {
    if (Test-Path $arq.Caminho) {
        $fs = [IO.File]::Open($arq.Caminho, 'Open', 'Read', 'ReadWrite')
        try {
            $tam = $fs.Length
            if ($tam -gt $arq.Pos) {
                $fs.Position = $arq.Pos
                $buf = New-Object byte[] ($tam - $arq.Pos)
                $n = $fs.Read($buf, 0, $buf.Length)
                $arq.Pos += $n
                $chars = New-Object char[] ($arq.Decoder.GetCharCount($buf, 0, $n))
                [void]$arq.Decoder.GetChars($buf, 0, $n, $chars, 0)
                $arq.Resto += -join $chars
            }
        } finally { $fs.Dispose() }
    }
    $partes = $arq.Resto -split "`r?`n"
    $arq.Resto = $partes[-1]
    for ($i = 0; $i -lt $partes.Count - 1; $i++) { & $AoLinha $partes[$i] }
    if ($Final -and $arq.Resto) { & $AoLinha $arq.Resto; $arq.Resto = '' }
}

function Start-Tarefa([string]$Exe, [string]$Argumentos, [scriptblock]$AoTerminar, [scriptblock]$AoLinha = $null, [string]$Tipo = '') {
    $id  = [guid]::NewGuid().ToString('N')
    $out = Join-Path $TempDir "$id.out.log"
    $err = Join-Path $TempDir "$id.err.log"
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList $Argumentos -RedirectStandardOutput $out `
                           -RedirectStandardError $err -WindowStyle Hidden -PassThru -ErrorAction Stop
    } catch {
        Write-Log "ERRO ao iniciar: $($_.Exception.Message)"
        Set-Status 'Não foi possível iniciar.'
        return
    }
    $null = $p.Handle   # necessário para ler o ExitCode depois
    if (-not $AoLinha) { $AoLinha = ${function:Show-Linha} }
    $script:Tarefa = @{
        Processo   = $p
        Tipo       = $Tipo
        AoTerminar = $AoTerminar
        AoLinha    = $AoLinha
        Arquivos   = @(
            @{ Caminho = $out; Pos = 0; Resto = ''; Decoder = [Text.Encoding]::UTF8.GetDecoder() },
            @{ Caminho = $err; Pos = 0; Resto = ''; Decoder = [Text.Encoding]::UTF8.GetDecoder() }
        )
    }
    if ($Tipo -ne 'conversao') { Set-BarraDl 0 }
    if ($Tipo -ne 'download')  { Set-BarraConv 0 }
    Set-Ocupado $true $Tipo
    $timer.Start()
}

$timer.Add_Tick({
    $t = $script:Tarefa
    if (-not $t) { $timer.Stop(); return }
    foreach ($a in $t.Arquivos) { Read-NovasLinhas $a $t.AoLinha }
    if ($t.Processo.HasExited) {
        $timer.Stop()
        Start-Sleep -Milliseconds 200
        foreach ($a in $t.Arquivos) { Read-NovasLinhas $a $t.AoLinha -Final; Remove-Item $a.Caminho -ErrorAction SilentlyContinue }
        $script:Tarefa = $null
        Set-Ocupado $false
        if ($t.AoTerminar) { & $t.AoTerminar $t.Processo.ExitCode }
    }
})

function Stop-Tarefa {
    $t = $script:Tarefa
    if (-not $t) { return }
    if ($t.Web) { $t.Web.CancelAsync(); return }   # download interno (instalação)
    if (-not $t.Processo.HasExited) { & taskkill.exe /PID $t.Processo.Id /T /F | Out-Null }
}

# Baixa um arquivo dentro do próprio programa (sem abrir outro processo), com progresso na barra.
# $Depois roda quando o download termina bem (ex.: extrair o zip); se lançar erro, a tarefa falha.
function Start-BaixarArquivo([string]$Url, [string]$Destino, [scriptblock]$Depois, [scriptblock]$AoTerminar) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    # Os eventos do download precisam chegar na thread da janela.
    if (-not [Threading.SynchronizationContext]::Current) {
        [Threading.SynchronizationContext]::SetSynchronizationContext((New-Object System.Windows.Threading.DispatcherSynchronizationContext($win.Dispatcher)))
    }
    $wc = New-Object System.Net.WebClient
    $wc.Headers['User-Agent'] = 'DownloaderDeVideos'
    $script:Tarefa = @{
        Processo   = [pscustomobject]@{ HasExited = $false; ExitCode = 0; Id = 0 }
        Web        = $wc
        Destino    = $Destino
        Depois     = $Depois
        AoTerminar = $AoTerminar
        AoLinha    = $null
        Arquivos   = @()
        Ultimo     = -1
    }
    $wc.Add_DownloadProgressChanged({
        param($s, $e)
        $t = $script:Tarefa
        if (-not $t -or $e.ProgressPercentage -eq $t.Ultimo -or $e.TotalBytesToReceive -le 0) { return }
        $t.Ultimo = $e.ProgressPercentage
        Show-Linha ('[download] {0}% de {1:N1} MB' -f $e.ProgressPercentage, ($e.TotalBytesToReceive / 1MB))
    })
    $wc.Add_DownloadFileCompleted({
        param($s, $e)
        $t = $script:Tarefa
        if (-not $t) { return }
        $codigo = 0
        if ($e.Cancelled) {
            Write-Log 'Download cancelado.'; $codigo = 2   # 2 = cancelado pelo usuário
        } elseif ($e.Error) {
            $erro = $e.Error; while ($erro.InnerException) { $erro = $erro.InnerException }
            Write-Log "ERROR: $($erro.Message)"; $codigo = 1
        } elseif ($t.Depois) {
            try { & $t.Depois } catch { Write-Log "ERROR: $($_.Exception.Message)"; $codigo = 1 }
        }
        if ($codigo -ne 0) { Remove-Item -LiteralPath $t.Destino -Force -ErrorAction SilentlyContinue }
        $t.Web.Dispose()
        $t.Processo.ExitCode = $codigo
        $t.Processo.HasExited = $true    # o timer encerra a tarefa e chama AoTerminar
    })
    Set-BarraDl 0; Set-BarraConv 0
    Set-Ocupado $true
    $timer.Start()
    $wc.DownloadFileAsync([Uri]$Url, $Destino)
}

function Install-YtDlp {
    Write-Log '== Baixando o yt-dlp (github.com/yt-dlp/yt-dlp) =='
    Set-Status 'Instalando o yt-dlp...'
    $script:TmpYtDlp = "$YtDlp.download"
    Start-BaixarArquivo $UrlYtDlp $script:TmpYtDlp {
        Move-Item -LiteralPath $script:TmpYtDlp -Destination $YtDlp -Force
        Write-Log 'yt-dlp instalado.'
    } {
        param($codigo)
        Update-Ferramentas
        if ($codigo -eq 0 -and (Test-Path $YtDlp)) {
            Set-Status 'yt-dlp instalado. Pronto para baixar.'
            if (-not (Test-FFmpeg)) {
                $r = [System.Windows.MessageBox]::Show(
                    "Recomendo instalar também o ffmpeg (~200 MB).`n`nSem ele, YouTube e Instagram baixam em qualidade menor, não dá para baixar em MP3 e o Conversor não funciona.`n`nInstalar agora?",
                    'ffmpeg', 'YesNo', 'Question')
                if ($r -eq 'Yes') { Install-FFmpeg }
            }
        } elseif ($codigo -eq 2) { Set-Status 'Instalação cancelada.' }
        else { Set-Status 'Falha ao baixar o yt-dlp. Verifique a internet e tente de novo.' }
    }
}

function Install-FFmpeg([scriptblock]$Depois = $null) {
    $script:DepoisFFmpeg = $Depois    # roda quando a instalação termina bem (ex.: continuar o download)
    Write-Log '== Baixando o ffmpeg (github.com/yt-dlp/FFmpeg-Builds) =='
    Set-Status 'Instalando o ffmpeg (pode demorar alguns minutos)...'
    $script:ZipFFmpeg = Join-Path $TempDir 'ffmpeg.zip'
    Start-BaixarArquivo $UrlFFmpeg $script:ZipFFmpeg {
        Set-Status 'Extraindo o ffmpeg...'
        $win.Dispatcher.Invoke([action]{}, 'Background')   # mostra o aviso antes de extrair
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($script:ZipFFmpeg)
        try {
            foreach ($nome in 'ffmpeg.exe', 'ffprobe.exe') {
                $entrada = $zip.Entries | Where-Object { $_.Name -eq $nome } | Select-Object -First 1
                if (-not $entrada) { throw "$nome não encontrado no pacote" }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entrada, (Join-Path $BinDir $nome), $true)
            }
        } finally { $zip.Dispose() }
        Remove-Item -LiteralPath $script:ZipFFmpeg -Force -ErrorAction SilentlyContinue
        Write-Log 'ffmpeg instalado.'
    } {
        param($codigo)
        Update-Ferramentas
        $depois = $script:DepoisFFmpeg; $script:DepoisFFmpeg = $null
        if ($codigo -eq 0) {
            Set-Status 'ffmpeg instalado. Tudo pronto.'
            if ($depois -and (Test-FFmpeg)) { & $depois }
        }
        elseif ($codigo -eq 2) { Set-Status 'Instalação cancelada.' }
        else { Set-Status 'Falha ao instalar o ffmpeg. Verifique a internet e tente de novo.' }
    }
}

# ------------------------------------------------------------------ Downloader
$LimiteMix = 25   # quantos vídeos o YouTube mostra no painel de um mix
function Get-ArgsFormato([int]$indice, [bool]$temFF) {
    if ($temFF) {
        switch ($indice) {
            0 { return '-f "bv*+ba/b" -S "res:1080,vcodec:h264,acodec:m4a" --merge-output-format mp4' }
            1 { return '-f "bv*+ba/b" --merge-output-format "mp4/mkv"' }
            2 { return '-x --audio-format mp3 --audio-quality 0' }
        }
    }
    if ($indice -eq 2) { return '-f "ba[ext=m4a]/ba"' }
    return '-f "b[ext=mp4]/b"'
}

function Add-Concluido([string]$caminho) {
    $item = New-Object System.Windows.Controls.ListBoxItem
    $item.Content = [IO.Path]::GetFileName($caminho)
    $item.Tag = $caminho
    $item.ToolTip = $caminho
    $item.Padding = New-Object System.Windows.Thickness(6, 5, 6, 5)
    $item.Add_MouseDoubleClick({ param($s) if (Test-Path -LiteralPath $s.Tag) { Start-Process -FilePath $s.Tag } })
    $ui.LstConcluidos.Items.Insert(0, $item)
    $ui.CardConcluidos.Visibility = 'Visible'
}

function Start-Download {
    if (-not (Test-Path $YtDlp)) {
        $r = [System.Windows.MessageBox]::Show('O yt-dlp ainda não foi instalado. Instalar agora (~18 MB)?', 'yt-dlp', 'YesNo', 'Question')
        if ($r -eq 'Yes') { Install-YtDlp }
        return
    }
    $urls = Get-Urls
    if ($urls.Count -eq 0) {
        [System.Windows.MessageBox]::Show('Cole pelo menos um link começando com http:// ou https://', 'Nenhum link') | Out-Null
        return
    }
    $pasta = $ui.TxtPasta.Text.Trim()
    if (-not $pasta) { $pasta = [Environment]::GetFolderPath('MyVideos'); $ui.TxtPasta.Text = $pasta }
    try { New-Item -ItemType Directory -Force -Path $pasta -ErrorAction Stop | Out-Null }
    catch { [System.Windows.MessageBox]::Show("Não consegui usar a pasta:`n$pasta", 'Erro') | Out-Null; return }
    $script:DlPasta = $pasta

    # Sem o ffmpeg, o YouTube (e outros sites) quase sempre falha: hoje eles só entregam
    # vídeo e áudio separados. Oferece instalar e continua o download sozinho em seguida.
    if (-not (Test-FFmpeg) -and -not $script:RecusouFFmpegDl) {
        $r = [System.Windows.MessageBox]::Show(
            "Para baixar do YouTube e da maioria dos sites é preciso o ffmpeg (~200 MB, só na primeira vez, do GitHub oficial do yt-dlp). Sem ele, muitos downloads falham.`n`nSim: instalar agora e baixar em seguida`nNão: tentar baixar sem o ffmpeg",
            'ffmpeg', 'YesNoCancel', 'Question')
        if ($r -eq 'Yes') { Install-FFmpeg { Start-Download }; return }
        if ($r -ne 'No') { return }
        $script:RecusouFFmpegDl = $true    # não pergunta de novo nesta sessão
    }

    # Mix do YouTube (list=RD...): o yt-dlp lê o mix como uma lista sem fim (centenas de
    # recomendações). Antes de baixar, troca cada mix pelos 25 vídeos que o YouTube mostra no painel.
    $mixes = @()
    if ($ui.ChkPlaylist.IsChecked) {
        $mixes = @($urls | Where-Object { $_ -match '(?i)(youtube\.com|youtu\.be)/.*[?&]list=RD(?!CLAK)[\w-]+' })
    }
    if ($mixes.Count -eq 0) { Start-DownloadUrls $urls; return }

    $id = [guid]::NewGuid().ToString('N')
    $script:Mix = @{
        Outros = @($urls | Where-Object { $mixes -notcontains $_ })
        Lista  = Join-Path $TempDir "mix-$id.txt"
        Ids    = Join-Path $TempDir "mixids-$id.txt"
    }
    [IO.File]::WriteAllLines($script:Mix.Lista, [string[]]$mixes)
    $a = @('--flat-playlist', '--yes-playlist', '--playlist-end', $LimiteMix,
           '--print-to-file', '"%(id)s"', ('"{0}"' -f $script:Mix.Ids), '-a', ('"{0}"' -f $script:Mix.Lista))
    if ($ui.CbCookies.SelectedIndex -gt 0) { $a += @('--cookies-from-browser', $ui.CbCookies.SelectedItem) }
    Write-Log ''
    Write-Log ("== Lendo {0} mix(es) do YouTube (até {1} vídeos cada, como no painel do mix) ==" -f $mixes.Count, $LimiteMix)
    Set-Status 'Lendo os vídeos do mix...' -Tela Downloader
    Start-Tarefa $YtDlp ($a -join ' ') {
        param($codigo)
        $m = $script:Mix
        Remove-Item $m.Lista -ErrorAction SilentlyContinue
        $ids = @()
        if (Test-Path $m.Ids) {
            $ids = @([IO.File]::ReadAllLines($m.Ids) | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^[\w-]{11}$' })
            Remove-Item $m.Ids -ErrorAction SilentlyContinue
        }
        $ids = @($ids | Select-Object -Unique)
        Write-Log ("Mix: {0} vídeo(s) encontrado(s)." -f $ids.Count)
        $todas = @($m.Outros) + @($ids | ForEach-Object { "https://www.youtube.com/watch?v=$_" })
        if ($todas.Count -eq 0) {
            Set-Status 'Não consegui ler os vídeos do mix. Veja os detalhes abaixo.' -Tela Downloader
            $ui.ExpLog.IsExpanded = $true
            return
        }
        Start-DownloadUrls $todas
    } -Tipo 'download'
}

function Start-DownloadUrls([string[]]$urls) {
    $pasta = $script:DlPasta
    $pastaArg = $pasta.TrimEnd('\'); if ($pastaArg.EndsWith(':')) { $pastaArg += '\.' }

    $id = [guid]::NewGuid().ToString('N')
    $lista  = Join-Path $TempDir "links-$id.txt"
    $feitos = Join-Path $TempDir "feitos-$id.txt"
    [IO.File]::WriteAllLines($lista, [string[]]$urls)

    $temFF = Test-FFmpeg
    if (-not $temFF) { Write-Log 'Aviso: ffmpeg não instalado: usando o melhor arquivo único disponível (qualidade pode ser menor; sem MP3).' }

    $a = @(
        '--newline', '--no-mtime', '--windows-filenames',
        '-P', ('"{0}"' -f $pastaArg),
        '-o', '"%(title).80B [%(id)s].%(ext)s"',
        (Get-ArgsFormato (Get-IndiceMarcado $radios) $temFF),
        $(if ($ui.ChkPlaylist.IsChecked) { '--yes-playlist' } else { '--no-playlist' }),
        '--print-to-file', 'after_move:filepath', ('"{0}"' -f $feitos),
        '-a', ('"{0}"' -f $lista)
    )
    if (Test-Path $FFmpegLocal) { $a += @('--ffmpeg-location', ('"{0}"' -f $BinDir)) }
    if ($ui.CbCookies.SelectedIndex -gt 0) { $a += @('--cookies-from-browser', $ui.CbCookies.SelectedItem) }

    Write-Log ''
    Write-Log ("== Baixando {0} link(s) para {1} ==" -f $urls.Count, $pasta)
    Set-Status 'Iniciando...' -Tela Downloader
    $script:Arquivos = @{ Lista = $lista; Feitos = $feitos }
    Start-Tarefa $YtDlp ($a -join ' ') {
        param($codigo)
        Remove-Item $script:Arquivos.Lista -ErrorAction SilentlyContinue
        $n = 0
        if (Test-Path $script:Arquivos.Feitos) {
            foreach ($f in [IO.File]::ReadAllLines($script:Arquivos.Feitos, [Text.Encoding]::UTF8)) {
                if ($f.Trim()) { Add-Concluido $f.Trim(); $n++ }
            }
            Remove-Item $script:Arquivos.Feitos -ErrorAction SilentlyContinue
        }
        if ($codigo -eq 0) {
            Set-BarraDl 100 $true
            Set-Status ("Concluído! {0} arquivo(s) baixado(s)." -f $n) -Tela Downloader
            Write-Log '== Concluído =='
        } else {
            Set-Status ("Terminou com erros ({0} arquivo(s) baixado(s)). Veja os detalhes abaixo." -f $n) -Tela Downloader
            $ui.ExpLog.IsExpanded = $true
            Write-Log '== Terminou com erros =='
            Write-Log 'Dicas: 1) clique em "Atualizar yt-dlp" e tente de novo;'
            Write-Log '       2) Instagram/X pedindo login: escolha o navegador em "Login pelo navegador" (Firefox funciona melhor) e feche-o durante o download.'
        }
    } -Tipo 'download'
}

# ------------------------------------------------------------------ Conversor (MP4 -> MP3)
$script:Fila = New-Object System.Collections.ArrayList
$script:Conv = $null

function Update-FilaVazia {
    $vazia = $ui.LstFila.Items.Count -eq 0
    $ui.TxtFilaVazia.Visibility = if ($vazia) { 'Visible' } else { 'Collapsed' }
    $ui.LstFila.Visibility      = if ($vazia) { 'Collapsed' } else { 'Visible' }
}

function Set-EstadoItem($obj, [string]$estado, [string]$texto, $pincel = $null) {
    $obj.Estado = $estado
    $obj.TxtStatus.Text = $texto
    Set-Cor $obj.TxtStatus ([System.Windows.Controls.TextBlock]::ForegroundProperty) $(if ($pincel) { $pincel } else { 'Suave' })
    # O X some enquanto o arquivo está sendo convertido (Hidden mantém o alinhamento).
    if ($obj.BtnX) { $obj.BtnX.Visibility = if ($estado -eq 'convertendo') { 'Hidden' } else { 'Visible' } }
}

function Remove-ItemFila($obj) {
    if ($obj.Estado -eq 'convertendo') { return }
    if ($script:Conv -and $obj.Estado -eq 'fila') { $script:Conv.Total-- }
    $ui.LstFila.Items.Remove($obj.Item)
    [void]$script:Fila.Remove($obj)
    Update-FilaVazia
    if (-not $script:Tarefa -and $script:Fila.Count -eq 0) { Set-BarraConv 0; Set-Status 'Adicione vídeos para começar.' -Tela Conversor }
}

function Add-ArquivoFila([string]$caminho) {
    foreach ($o in $script:Fila) {
        if ($o.Entrada -eq $caminho -and $o.Estado -in @('fila', 'convertendo')) { return }
    }
    $dock = New-Object System.Windows.Controls.DockPanel
    $x = New-Object System.Windows.Controls.Button
    $x.Style = $win.FindResource('BotaoX')
    $x.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
    $x.VerticalAlignment = 'Center'
    [System.Windows.Controls.DockPanel]::SetDock($x, 'Right')
    $st = New-Object System.Windows.Controls.TextBlock
    $st.Margin = New-Object System.Windows.Thickness(12, 0, 0, 0)
    $st.VerticalAlignment = 'Center'
    [System.Windows.Controls.DockPanel]::SetDock($st, 'Right')
    $nm = New-Object System.Windows.Controls.TextBlock
    $nm.Text = [IO.Path]::GetFileName($caminho)
    $nm.TextTrimming = 'CharacterEllipsis'
    $nm.VerticalAlignment = 'Center'
    [void]$dock.Children.Add($x); [void]$dock.Children.Add($st); [void]$dock.Children.Add($nm)

    $item = New-Object System.Windows.Controls.ListBoxItem
    $item.Content = $dock
    $item.ToolTip = $caminho
    $item.Padding = New-Object System.Windows.Thickness(6, 4, 4, 4)
    $obj = @{ Entrada = $caminho; Saida = $null; Estado = 'fila'; Item = $item; TxtStatus = $st; BtnX = $x }
    $item.Tag = $obj
    $x.Tag = $obj
    $x.Add_Click({ param($s) Remove-ItemFila $s.Tag })
    $item.Add_MouseDoubleClick({
        param($s)
        $o = $s.Tag
        if ($o.Estado -eq 'ok' -and (Test-Path -LiteralPath $o.Saida)) { Start-Process -FilePath $o.Saida }
    })
    Set-EstadoItem $obj 'fila' 'Na fila'
    [void]$script:Fila.Add($obj)
    [void]$ui.LstFila.Items.Add($item)
    if ($script:Conv) { $script:Conv.Total++ }
    Update-FilaVazia
}

function Add-Arquivos($caminhos) {
    $aceitos = 0; $ignorados = 0
    foreach ($c in $caminhos) {
        if (Test-Path -LiteralPath $c -PathType Container) {
            foreach ($f in Get-ChildItem -LiteralPath $c -Filter '*.mp4' -File) { Add-ArquivoFila $f.FullName; $aceitos++ }
        } elseif ([IO.Path]::GetExtension($c) -ieq '.mp4') {
            Add-ArquivoFila $c; $aceitos++
        } else { $ignorados++ }
    }
    if ($script:Tarefa) { return }
    if ($ignorados -gt 0) {
        $ui.TxtStatusConv.Text = "$ignorados arquivo(s) ignorado(s): por enquanto o conversor aceita só MP4."
    } elseif ($aceitos -gt 0) {
        $ui.TxtStatusConv.Text = 'Pronto. Clique em "Converter para MP3".'
    }
    $ui.TxtDetalheConv.Text = ''
}

function Start-Conversao {
    if (-not (Test-FFmpeg)) {
        $r = [System.Windows.MessageBox]::Show('Para converter é preciso o ffmpeg (~200 MB). Instalar agora?', 'ffmpeg', 'YesNo', 'Question')
        if ($r -eq 'Yes') { Install-FFmpeg }
        return
    }
    $pendentes = @($script:Fila | Where-Object { $_.Estado -eq 'fila' })
    if ($pendentes.Count -eq 0) {
        [System.Windows.MessageBox]::Show('Arraste um ou mais vídeos MP4 para a área de cima primeiro.', 'Nenhum vídeo na fila') | Out-Null
        return
    }
    if (-not $ui.ChkMesmaPasta.IsChecked) {
        $p = $ui.TxtPastaConv.Text.Trim()
        try { New-Item -ItemType Directory -Force -Path $p -ErrorAction Stop | Out-Null }
        catch { [System.Windows.MessageBox]::Show("Não consegui usar a pasta:`n$p", 'Erro') | Out-Null; return }
    }
    $script:Conv = @{ Total = $pendentes.Count; Feitos = 0; Erros = 0; Indice = 0; Cancelado = $false; Obj = $null; Duracao = 0; Erro = '' }
    Start-ProximaConversao
}

function Get-SaidaLivre([string]$pasta, [string]$base) {
    $saida = Join-Path $pasta "$base.mp3"
    $i = 1
    while (Test-Path -LiteralPath $saida) { $saida = Join-Path $pasta "$base ($i).mp3"; $i++ }
    return $saida
}

function Start-ProximaConversao {
    $c = $script:Conv
    $obj = $script:Fila | Where-Object { $_.Estado -eq 'fila' } | Select-Object -First 1
    if ($c.Cancelado -or -not $obj) {
        $script:Conv = $null
        if ($c.Cancelado)         { Set-Status ("Cancelado. {0} de {1} convertido(s)." -f $c.Feitos, $c.Total) -Tela Conversor }
        elseif ($c.Erros -gt 0)   { Set-BarraConv 100; Set-Status ("Terminou: {0} convertido(s), {1} com erro (passe o mouse no item para ver o motivo)." -f $c.Feitos, $c.Erros) -Tela Conversor }
        else                      { Set-BarraConv 100 $true; Set-Status ("Pronto! {0} arquivo(s) convertido(s). Dois cliques para ouvir." -f $c.Feitos) -Tela Conversor }
        return
    }
    if (-not (Test-Path -LiteralPath $obj.Entrada)) {
        Set-EstadoItem $obj 'erro' 'Arquivo não encontrado' 'Erro'
        $c.Erros++; $c.Indice++
        Start-ProximaConversao; return
    }
    $pasta = if ($ui.ChkMesmaPasta.IsChecked) { Split-Path -Parent $obj.Entrada } else { $ui.TxtPastaConv.Text.Trim() }
    $obj.Saida = Get-SaidaLivre $pasta ([IO.Path]::GetFileNameWithoutExtension($obj.Entrada))
    $c.Obj = $obj; $c.Duracao = 0; $c.Erro = ''
    Set-EstadoItem $obj 'convertendo' 'Convertendo... 0%' 'Laranja'
    $kbps = $valoresKbps[(Get-IndiceMarcado $radiosKbps)]

    $argumentos = '-hide_banner -nostdin -y -i "{0}" -vn -c:a libmp3lame -b:a {1}k -progress pipe:1 -nostats "{2}"' -f $obj.Entrada, $kbps, $obj.Saida
    Start-Tarefa (Get-FFmpegExe) $argumentos {
        param($codigo)
        $c = $script:Conv
        $o = $c.Obj
        if ($c.Cancelado) {
            Set-EstadoItem $o 'fila' 'Na fila (cancelado)'
            Remove-Item -LiteralPath $o.Saida -ErrorAction SilentlyContinue
        } elseif ($codigo -eq 0 -and (Test-Path -LiteralPath $o.Saida)) {
            Set-EstadoItem $o 'ok' 'Pronto ✓' 'Ok'
            $o.Item.ToolTip = "Salvo em: $($o.Saida)`nDois cliques para ouvir."
            $c.Feitos++
        } else {
            $motivo = if ($c.Erro -match 'does not contain any stream|matches no streams') { 'Sem áudio' } else { 'Erro' }
            Set-EstadoItem $o 'erro' $motivo 'Erro'
            $o.Item.ToolTip = if ($motivo -eq 'Sem áudio') { "Este vídeo não tem faixa de áudio.`n$($o.Entrada)" } else { "$($o.Entrada)`n$($c.Erro.Trim())" }
            Remove-Item -LiteralPath $o.Saida -ErrorAction SilentlyContinue
            $c.Erros++
        }
        $c.Indice++
        Start-ProximaConversao
    } {
        param($linha)
        $c = $script:Conv
        if (-not $c) { return }
        $ci = [Globalization.CultureInfo]::InvariantCulture
        if ($linha -match 'Duration: (\d+):(\d+):(\d+(?:\.\d+)?)') {
            $c.Duracao = [int]$Matches[1] * 3600 + [int]$Matches[2] * 60 + [double]::Parse($Matches[3], $ci)
        } elseif ($linha -match '^out_time=(\d+):(\d+):(\d+(?:\.\d+)?)') {
            if ($c.Duracao -gt 0) {
                $seg = [int]$Matches[1] * 3600 + [int]$Matches[2] * 60 + [double]::Parse($Matches[3], $ci)
                $frac = [Math]::Min([double]1, [Math]::Max([double]0, [double]($seg / $c.Duracao)))
                $pct = [int]($frac * 100)
                $c.Obj.TxtStatus.Text = "Convertendo... $pct%"
                $ui.BarraConv.Value = (($c.Indice + $frac) / [Math]::Max(1, $c.Total)) * 100
                $ui.TxtDetalheConv.Text = "$pct%"
            }
        } elseif ($linha -match 'Error|Invalid|No such file|does not contain|matches no streams|Permission denied') {
            if ($c.Erro.Length -lt 1000) { $c.Erro += $linha.Trim() + "`n" }
        }
    } -Tipo 'conversao'

    if ($script:Tarefa) {
        $ui.TxtStatusConv.Text = ('Convertendo {0} de {1}: {2}' -f ($c.Indice + 1), $c.Total, [IO.Path]::GetFileName($obj.Entrada))
    } else {
        Set-EstadoItem $obj 'erro' 'Erro ao iniciar' 'Erro'
        $script:Conv = $null
    }
}

# ------------------------------------------------------------------ Eventos: tela inicial
$ui.BtnIrDownloader.Add_Click({ Show-Tela 'Downloader' })
$ui.BtnIrConversor.Add_Click({ Show-Tela 'Conversor' })
$ui.BtnVoltarDl.Add_Click({ Show-Tela 'Inicio' })
$ui.BtnVoltarConv.Add_Click({ Show-Tela 'Inicio' })

# ------------------------------------------------------------------ Eventos: downloader
$ui.TxtUrls.Add_TextChanged({ Update-Resumo })

# Ao colar (Ctrl+V, botão direito ou Shift+Insert) o cursor já vai para a linha de baixo, pronto para o próximo link.
[System.Windows.DataObject]::AddPastingHandler($ui.TxtUrls, [System.Windows.DataObjectPastingEventHandler]{
    param($s, $e)
    if (-not $e.DataObject.GetDataPresent([System.Windows.DataFormats]::UnicodeText)) { return }
    $colado = ([string]$e.DataObject.GetData([System.Windows.DataFormats]::UnicodeText)).Trim()
    if (-not $colado) { $e.CancelCommand(); return }
    $tb = $ui.TxtUrls
    $ini = $tb.SelectionStart; $fim = $ini + $tb.SelectionLength
    $antes = $tb.Text.Substring(0, $ini); $depois = $tb.Text.Substring($fim)
    # Colando no meio de um texto (editando um link): cola normalmente, sem pular linha.
    if ($depois -and -not $depois.StartsWith("`r") -and -not $depois.StartsWith("`n")) { return }
    # Cursor no fim de uma linha que já tem um link: o novo vai para uma linha própria.
    if ($antes -and -not $antes.EndsWith("`n")) { $colado = "`r`n" + $colado }
    if (-not $depois) { $colado += "`r`n" }
    $e.CancelCommand()
    $tb.SelectedText = ''
    $tb.Text = $antes + $colado + $depois
    $pos = $antes.Length + $colado.Length
    # Já existe uma quebra logo depois: pula por cima dela.
    if ($tb.Text.Substring($pos).StartsWith("`r`n")) { $pos += 2 } elseif ($tb.Text.Substring($pos).StartsWith("`n")) { $pos += 1 }
    $tb.CaretIndex = $pos
    $tb.ScrollToLine([Math]::Max(0, $tb.GetLineIndexFromCharacterIndex([Math]::Min($pos, [Math]::Max(0, $tb.Text.Length - 1)))))
})

$ui.BtnColar.Add_Click({
    $t = [System.Windows.Clipboard]::GetText()
    if ($t) {
        if ($ui.TxtUrls.Text -and -not $ui.TxtUrls.Text.EndsWith("`n")) { $ui.TxtUrls.AppendText("`r`n") }
        $ui.TxtUrls.AppendText($t.Trim() + "`r`n")
        # Deixa o cursor na linha nova, pronto para colar o próximo.
        $ui.TxtUrls.Focus() | Out-Null
        $ui.TxtUrls.CaretIndex = $ui.TxtUrls.Text.Length
        $ui.TxtUrls.ScrollToEnd()
    }
})

$ui.BtnLimpar.Add_Click({ $ui.TxtUrls.Clear() })

$ui.BtnPasta.Add_Click({
    $p = Select-Pasta $ui.TxtPasta.Text 'Escolha onde salvar os vídeos'
    if ($p) { $ui.TxtPasta.Text = $p }
})

$ui.BtnAbrir.Add_Click({
    $p = $ui.TxtPasta.Text.Trim()
    if ($p -and (Test-Path $p)) { Start-Process explorer.exe "`"$p`"" }
})

$ui.BtnMostrar.Add_Click({
    $item = $ui.LstConcluidos.SelectedItem
    if (-not $item -and $ui.LstConcluidos.Items.Count) { $item = $ui.LstConcluidos.Items[0] }
    if ($item -and (Test-Path -LiteralPath $item.Tag)) { Start-Process explorer.exe "/select,`"$($item.Tag)`"" }
})

$ui.BtnBaixar.Add_Click({ Start-Download })

$ui.BtnCancelar.Add_Click({
    if ($script:Tarefa) {
        Stop-Tarefa
        Write-Log '== Cancelado pelo usuário =='
        Set-Status 'Cancelado.' -Tela Downloader
    }
})

$ui.BtnAtualizar.Add_Click({
    if (-not (Test-Path $YtDlp)) { Install-YtDlp; return }
    Write-Log '== Atualizando o yt-dlp =='
    Set-Status 'Atualizando o yt-dlp...' -Tela Downloader
    Start-Tarefa $YtDlp '-U' { param($c) if ($c -eq 0) { Set-Status 'yt-dlp atualizado.' -Tela Downloader } else { Set-Status 'Falha ao atualizar o yt-dlp.' -Tela Downloader } } -Tipo 'download'
})

$ui.BtnFFmpeg.Add_Click({ Install-FFmpeg })

# ------------------------------------------------------------------ Eventos: conversor
$aoArrastarSobre = {
    param($s, $e)
    $e.Effects = if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }
    $e.Handled = $true
}
$aoEntrar = {
    param($s, $e)
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        Set-Cor $ui.ZonaBorda ([System.Windows.Shapes.Shape]::StrokeProperty) 'Laranja'
        Set-Cor $ui.ZonaBorda ([System.Windows.Shapes.Shape]::FillProperty) 'ZonaFundoAtivo'
        $ui.TxtZona.Text = 'Solte para adicionar'
    }
}
$aoSair = {
    Set-Cor $ui.ZonaBorda ([System.Windows.Shapes.Shape]::StrokeProperty) 'ZonaBorda'
    Set-Cor $ui.ZonaBorda ([System.Windows.Shapes.Shape]::FillProperty) 'ZonaFundo'
    $ui.TxtZona.Text = 'Arraste seus vídeos MP4 para cá'
}
$aoSoltar = {
    param($s, $e)
    & $aoSair
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        Add-Arquivos ([string[]]$e.Data.GetData([System.Windows.DataFormats]::FileDrop))
    }
    $e.Handled = $true
}
foreach ($alvo in @($ui.ZonaSoltar, $ui.LstFila)) {
    $alvo.Add_DragEnter($aoEntrar)
    $alvo.Add_DragOver($aoArrastarSobre)
    $alvo.Add_DragLeave($aoSair)
    $alvo.Add_Drop($aoSoltar)
}

$ui.ZonaSoltar.Add_MouseLeftButtonUp({
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Escolha os vídeos MP4'
    $dlg.Filter = 'Vídeos MP4 (*.mp4)|*.mp4'
    $dlg.Multiselect = $true
    if ($dlg.ShowDialog($win)) { Add-Arquivos $dlg.FileNames }
})
$ui.ZonaSoltar.Add_MouseEnter({ if (-not $script:Tarefa) { Set-Cor $ui.ZonaBorda ([System.Windows.Shapes.Shape]::StrokeProperty) 'Laranja' } })
$ui.ZonaSoltar.Add_MouseLeave({ Set-Cor $ui.ZonaBorda ([System.Windows.Shapes.Shape]::StrokeProperty) 'ZonaBorda' })

$ui.ChkMesmaPasta.Add_Checked({ $ui.GridPastaConv.IsEnabled = $false })
$ui.ChkMesmaPasta.Add_Unchecked({ $ui.GridPastaConv.IsEnabled = $true })

$ui.BtnPastaConv.Add_Click({
    $p = Select-Pasta $ui.TxtPastaConv.Text 'Escolha onde salvar os MP3'
    if ($p) { $ui.TxtPastaConv.Text = $p }
})

$ui.BtnConverter.Add_Click({ Start-Conversao })

$ui.BtnCancelarConv.Add_Click({
    if ($script:Conv) { $script:Conv.Cancelado = $true }
    Stop-Tarefa
})

$ui.BtnLimparConv.Add_Click({
    foreach ($o in @($script:Fila)) {
        if ($o.Estado -ne 'convertendo') { $ui.LstFila.Items.Remove($o.Item); [void]$script:Fila.Remove($o) }
    }
    Update-FilaVazia
    Set-BarraConv 0
    Set-Status 'Adicione vídeos para começar.' -Tela Conversor
})

$ui.BtnMostrarConv.Add_Click({
    $item = $ui.LstFila.SelectedItem
    $alvo = $null
    if ($item -and $item.Tag.Saida -and (Test-Path -LiteralPath $item.Tag.Saida)) { $alvo = $item.Tag.Saida }
    elseif ($item) { $alvo = $item.Tag.Entrada }
    else {
        $ok = $script:Fila | Where-Object { $_.Estado -eq 'ok' } | Select-Object -Last 1
        if ($ok) { $alvo = $ok.Saida } elseif ($script:Fila.Count) { $alvo = $script:Fila[0].Entrada }
    }
    if ($alvo -and (Test-Path -LiteralPath $alvo)) { Start-Process explorer.exe "/select,`"$alvo`"" }
})

$ui.BtnFFmpegConv.Add_Click({ Install-FFmpeg })

# ------------------------------------------------------------------ Atualização automática
# Ao abrir, o programa lê versao.txt no repositório:
#   linha 1: número da versão (ex.: 1.4)
#   linha 2: SHA-256 do DownloaderDeVideos.ps1 publicado
#   demais linhas (opcional): novidades, mostradas na pergunta
# Se for mais nova, pergunta; ao aceitar, baixa, confere o SHA-256, troca o arquivo e reabre.
# Sem internet ou com qualquer erro, segue com a versão atual sem incomodar.
$script:Reiniciar = $false

function Test-Atualizacao {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if (-not [Threading.SynchronizationContext]::Current) {
        [Threading.SynchronizationContext]::SetSynchronizationContext((New-Object System.Windows.Threading.DispatcherSynchronizationContext($win.Dispatcher)))
    }
    $wc = New-Object System.Net.WebClient
    $wc.Headers['User-Agent'] = 'DownloaderDeVideos'
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Add_DownloadStringCompleted({
        param($s, $e)
        $s.Dispose()
        if ($e.Cancelled -or $e.Error) { return }
        try {
            $linhas = @($e.Result.TrimStart([char]0xFEFF) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            $nova = [version]$linhas[0]
            $hash = $linhas[1].ToUpperInvariant()
            if ($nova -le [version]$Versao -or $hash -notmatch '^[0-9A-F]{64}$') { return }
            $notas = (@($linhas | Select-Object -Skip 2) | ForEach-Object { "• $_" }) -join "`n"
        } catch { return }
        if ($script:Tarefa) { return }   # algo em andamento: pergunta na próxima vez que abrir
        $msg = "Há uma nova versão do programa: $nova (você está com a $Versao)."
        if ($notas) { $msg += "`n`nNovidades:`n$notas" }
        $msg += "`n`nAtualizar agora? O programa reabre sozinho em seguida."
        $r = [System.Windows.MessageBox]::Show($win, $msg, 'Atualização disponível', 'YesNo', 'Information')
        if ($r -eq 'Yes') { Install-Atualizacao $nova $hash }
    })
    $u = "$UrlAtualizacao/versao.txt"
    if ($u -match '^https?:') { $u += '?t=' + [DateTime]::UtcNow.Ticks }   # evita receber uma cópia antiga do cache
    $wc.DownloadStringAsync([Uri]$u)
}

function Install-Atualizacao([version]$nova, [string]$hash) {
    Write-Log ''
    Write-Log "== Atualizando o programa para a versão $nova =="
    Set-Status "Baixando a versão $nova..."
    $script:NovaVersao = @{ Hash = $hash; Temp = "$ArquivoApp.novo" }
    Start-BaixarArquivo "$UrlAtualizacao/DownloaderDeVideos.ps1" $script:NovaVersao.Temp {
        $n = $script:NovaVersao
        $real = (Get-FileHash -LiteralPath $n.Temp -Algorithm SHA256).Hash
        if ($real -ne $n.Hash) { throw 'o arquivo baixado não confere (SHA-256 diferente do versao.txt).' }
        $erros = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($n.Temp, [ref]$null, [ref]$erros)
        if ($erros) { throw 'o arquivo baixado tem erros e não foi instalado.' }
        Copy-Item -LiteralPath $ArquivoApp -Destination "$ArquivoApp.anterior" -Force   # cópia da versão atual, por garantia
        Move-Item -LiteralPath $n.Temp -Destination $ArquivoApp -Force
        Write-Log 'Atualização instalada.'
    } {
        param($codigo)
        if ($codigo -eq 0) {
            Set-Status 'Atualizado! Reabrindo...'
            $script:Reiniciar = $true
            $win.Close()
        } elseif ($codigo -eq 2) { Set-Status 'Atualização cancelada.' }
        else {
            Set-Status 'Não foi possível atualizar agora. O programa continua na versão atual.'
            $ui.ExpLog.IsExpanded = $true
        }
    }
}

# ------------------------------------------------------------------ Janela
$win.Add_ContentRendered({
    Update-Ferramentas
    Update-Resumo
    Update-FilaVazia
    Write-Log "Downloader e Conversor de Vídeos - versão $Versao"
    if (-not $env:DOWNLOADER_TESTE) { Test-Atualizacao }
    Write-Log 'Sites suportados: YouTube, X/Twitter, Instagram, TikTok e mais de 1000 outros (via yt-dlp).'
    Write-Log 'Baixe apenas conteúdo que você tem direito de baixar.'
})

$win.Add_Closing({
    if ($script:Conv) { $script:Conv.Cancelado = $true }
    Stop-Tarefa
    try {
        @{
            Pasta = $ui.TxtPasta.Text; Formato = (Get-IndiceMarcado $radios); Cookies = $ui.CbCookies.SelectedIndex
            Kbps = (Get-IndiceMarcado $radiosKbps); MesmaPasta = [bool]$ui.ChkMesmaPasta.IsChecked; PastaConv = $ui.TxtPastaConv.Text
            Tema = $script:Tema
        } | ConvertTo-Json | Set-Content -Path $ConfigFile -Encoding UTF8
    } catch {}
})

# Tema: botão de sol/lua nas três telas; a escolha fica salva no config.json.
$alternarTema = { Set-Tema $(if ($script:Tema -eq 'Escuro') { 'Claro' } else { 'Escuro' }) }
foreach ($b in @($ui.BtnTemaInicio, $ui.BtnTemaDl, $ui.BtnTemaConv)) { $b.Add_Click($alternarTema) }
$win.Add_SourceInitialized({ Set-BarraTitulo ($script:Tema -eq 'Escuro') })
Set-Tema ([string]$Config.Tema)

Show-Tela 'Inicio'
if ($env:DOWNLOADER_TESTE) { return }   # usado só para testes automáticos

# Instância única: guarda o identificador da janela e atende pedidos de "mostrar"
# vindos de uma nova tentativa de abrir o programa.
$script:EventoMostrar = New-Object System.Threading.EventWaitHandle($false, 'AutoReset', $NomeEvento)
$win.Add_SourceInitialized({
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($win)).Handle
    try { Set-Content -Path $ArquivoJanela -Value $hwnd.ToInt64() } catch {}
})
$timerInstancia = New-Object System.Windows.Threading.DispatcherTimer
$timerInstancia.Interval = [TimeSpan]::FromMilliseconds(300)
$timerInstancia.Add_Tick({
    if ($script:EventoMostrar.WaitOne(0)) {
        if ($win.WindowState -eq 'Minimized') { $win.WindowState = 'Normal' }
        [void]$win.Activate()
        $win.Topmost = $true; $win.Topmost = $false   # garante que fique por cima das outras janelas
    }
})
$timerInstancia.Start()

try {
    [void]$win.ShowDialog()
} finally {
    $timerInstancia.Stop()
    Remove-Item -Path $ArquivoJanela -ErrorAction SilentlyContinue
    if ($script:Mutex) { try { $script:Mutex.ReleaseMutex() } catch {}; $script:Mutex.Dispose() }
    if ($script:Reiniciar) {
        # Reabre já na versão nova (o mutex foi liberado acima, então a nova janela pode abrir).
        $bat = Join-Path $AppDir 'Abrir Downloader.bat'
        if (Test-Path -LiteralPath $bat) { Start-Process -FilePath $bat -WindowStyle Hidden }
        else { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$ArquivoApp`"" }
    }
}
