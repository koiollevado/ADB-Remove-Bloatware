#!/usr/bin/env bash
# Uso: ./debloat.sh listar|desativar|remover|restaurar [lista.txt]

acao="$1"
lista="${2:-bloatware.txt}"
log="debloat-$(date +%Y%m%d-%H%M%S).log"

# </dev/null impede que o adb "engula" as linhas da lista dentro do loop
adbsh() { adb shell "$@" </dev/null 2>&1 | tr -d '\r'; }

case "$acao" in
  listar|desativar|remover|restaurar) ;;
  *) echo "Uso: $0 listar|desativar|remover|restaurar [lista.txt]"; exit 1 ;;
esac

tem() { command -v "$1" >/dev/null 2>&1; }
sim() { local r; read -r -p "$1 (s/N) " r </dev/tty; [ "$r" = "s" ] || [ "$r" = "S" ]; }

# $1 = instalar | atualizar
gerenciar_adb() {
  if tem winget; then
    local op=install; [ "$1" = atualizar ] && op=upgrade
    winget "$op" --id Google.PlatformTools -e
  elif tem brew; then
    local op=install; [ "$1" = atualizar ] && op=upgrade
    brew "$op" --cask android-platform-tools
  elif tem apt-get; then
    sudo apt-get update
    if [ "$1" = atualizar ]; then sudo apt-get install --only-upgrade adb
    else sudo apt-get install adb; fi
  elif tem dnf; then
    local op=install; [ "$1" = atualizar ] && op=upgrade
    sudo dnf "$op" android-tools
  elif tem pacman; then
    if [ "$1" = atualizar ]; then echo "Atualize o sistema todo com: sudo pacman -Syu"
    else sudo pacman -S android-tools; fi
  else
    echo "Gerenciador não reconhecido. Baixe o Platform Tools no site developer.android.com"
    return 1
  fi
}

if ! tem adb; then
  sim "ADB não encontrado. Deseja instalar?" || exit 1
  gerenciar_adb instalar
  hash -r
  tem adb || { echo "Feche e reabra o terminal e rode o script de novo. Se persistir, instale manualmente."; exit 1; }
else
  adb version | head -n 2
  sim "Procurar atualização do ADB?" && gerenciar_adb atualizar
fi

[ "$(adb get-state 2>/dev/null)" = "device" ] || {
  echo "Conecte UM aparelho, ative a Depuração USB e autorize o computador."; exit 1; }

sdk=$(adbsh getprop ro.build.version.sdk)
versao=$(adbsh getprop ro.build.version.release)
echo "Android $versao (API $sdk)"
case "$sdk" in ''|*[!0-9]*) echo "Não foi possível ler a versão."; exit 1 ;; esac

if [ "$sdk" -lt 26 ]; then
  echo "AVISO: abaixo do Android 8, este script não garante restaurar apps removidos."
  if [ "$acao" = "remover" ]; then
    read -r -p "[d]esativar (reversível), [r]emover mesmo assim ou [c]ancelar? " r </dev/tty
    case "$r" in
      d|D) acao=desativar ;;
      r|R) sim "Tem certeza? A remoção pode ser definitiva." || exit 0 ;;
      *) exit 0 ;;
    esac
  elif [ "$acao" = "restaurar" ]; then
    echo "Apps desativados serão reativados; os removidos podem não voltar."
  fi
fi

if [ "$acao" = "listar" ]; then
  adbsh pm list packages -s | sed 's/^package://' | sort > apps-sistema.txt
  adbsh pm list packages -3 | sed 's/^package://' | sort > apps-usuario.txt
  echo "Gerados: apps-sistema.txt e apps-usuario.txt"
  exit 0
fi

[ -f "$lista" ] || { echo "Arquivo $lista não encontrado."; exit 1; }

# Remove CR do Windows, comentários, espaços e linhas vazias
pacotes=$(tr -d '\r' < "$lista" | sed 's/#.*//; s/[[:space:]]//g' | grep -v '^$')
[ -n "$pacotes" ] || { echo "A lista está vazia."; exit 1; }

echo "Aparelho: $(adbsh getprop ro.product.model)"
echo "$pacotes"
read -r -p "Confirmar '$acao' nos pacotes acima? (s/N) " resp
[ "$resp" = "s" ] || [ "$resp" = "S" ] || exit 0

# -u inclui os pacotes já removidos para o usuário 0
existentes=$(adbsh pm list packages -u | sed 's/^package://')
usuario=$(adbsh pm list packages -3 | sed 's/^package://')

while IFS= read -r pkg; do
  # Trava de segurança: pacotes essenciais nunca são alterados
  if [ "$acao" != "restaurar" ]; then
    case "$pkg" in
      android|com.android.systemui|com.android.settings|com.android.phone|\
      com.android.providers.*|com.google.android.gms|com.google.android.gsf|\
      com.android.vending|*packageinstaller*|*permissioncontroller*|*webview*)
        echo "PROTEGIDO  $pkg" | tee -a "$log"; continue ;;
    esac
  fi

  if ! echo "$existentes" | grep -Fxq "$pkg"; then
    echo "AUSENTE    $pkg" | tee -a "$log"; continue
  fi

  case "$acao" in
    desativar)
      adbsh am force-stop "$pkg" >/dev/null
      saida=$(adbsh pm disable-user --user 0 "$pkg") ;;
    remover)
      # App instalado pelo usuário não volta com o restaurar
      cmd_rem="uninstall"
      if echo "$usuario" | grep -Fxq "$pkg"; then
        read -r -p "$pkg não poderá ser restaurado: [d]esativar, [r]emover ou [p]ular? " r </dev/tty
        case "$r" in d|D) cmd_rem="disable-user" ;; r|R) ;; *) continue ;; esac
      fi
      saida=$(adbsh pm "$cmd_rem" --user 0 "$pkg") ;;
    restaurar)
      adbsh cmd package install-existing "$pkg" >/dev/null
      saida=$(adbsh pm enable "$pkg") ;;
  esac

  echo "$pkg -> $saida" | tee -a "$log"
done <<< "$pacotes"

echo "Concluído. Log: $log"
