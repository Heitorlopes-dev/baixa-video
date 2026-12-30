import { useEffect, useRef } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import { getVersion } from "@tauri-apps/api/app";
import { relaunch } from "@tauri-apps/plugin-process";
import { check, type Update } from "@tauri-apps/plugin-updater";
import { commands } from "../bindings";
import { engineErrorMessage } from "../lib/engines/android";
import { isNewer } from "../lib/version";
import { isStaleYtDlp, isUpdateCheckDue } from "../lib/ytdlp";
import { usePlatform } from "./usePlatform";

/**
 * Confere uma vez, ao abrir o app, se há versão nova na última Release.
 * Sem internet ou sem latest.json a consulta falha em silêncio: não é erro do usuário.
 */
export function useUpdateCheck() {
  // A atualização automática do app só existe no desktop (no Android não há o plugin).
  const platform = usePlatform();
  return useQuery({
    queryKey: ["app-update"],
    queryFn: () => check(),
    enabled: platform === "desktop",
    retry: false,
    staleTime: Number.POSITIVE_INFINITY,
    refetchOnWindowFocus: false,
  });
}

/** Baixa e instala a atualização. No Windows o instalador fecha o app e abre a versão nova. */
export function useInstallUpdate(onProgress: (percent: number | null) => void) {
  return useMutation({
    mutationFn: async (update: Update) => {
      let total = 0;
      let downloaded = 0;
      await update.downloadAndInstall((event) => {
        if (event.event === "Started") {
          total = event.data.contentLength ?? 0;
          onProgress(total > 0 ? 0 : null);
        } else if (event.event === "Progress") {
          downloaded += event.data.chunkLength;
          if (total > 0) onProgress(Math.min(100, (downloaded / total) * 100));
        }
      });
      await relaunch();
    },
  });
}

/**
 * Se o botão "Atualizar yt-dlp" pode funcionar. No AppImage não pode: o yt-dlp
 * fica num sistema de arquivos só de leitura e chega novo junto com o app.
 */
export function useCanUpdateYtDlp() {
  return useQuery({
    queryKey: ["can-update-ytdlp"],
    queryFn: async () => !(await commands.isAppimage()),
    retry: false,
    staleTime: Number.POSITIVE_INFINITY,
  });
}

/**
 * Android: versão nova publicada? Lê o latest.json pela ponte (o Kotlin busca; a tela
 * não chama serviço externo) e devolve o link do APK só se a versão for maior.
 */
export function useAndroidUpdate() {
  const platform = usePlatform();
  return useQuery({
    queryKey: ["android-update"],
    enabled: platform === "android",
    retry: false,
    staleTime: Number.POSITIVE_INFINITY,
    refetchOnWindowFocus: false,
    queryFn: async () => {
      const [result, currentVersion] = await Promise.all([commands.engineLatestRelease(), getVersion()]);
      if (result.status === "error") throw new Error(engineErrorMessage(result.error));
      const { version, apkUrl } = result.data;
      return apkUrl && isNewer(version, currentVersion) ? { version, currentVersion, url: apkUrl } : null;
    },
  });
}

/** Data da última procura de yt-dlp novo que deu certo no desktop. */
const LAST_CHECK_KEY = "ytdlp-ultima-procura";

/** Android: a versão instalada está velha? */
async function isAndroidUpdateDue(): Promise<boolean> {
  const result = await commands.engineVersion();
  if (result.status === "error") throw new Error(engineErrorMessage(result.error));
  return isStaleYtDlp(result.data, new Date());
}

/** Desktop: passou uma semana da última procura? No AppImage nunca: lá o yt-dlp não consegue se trocar. */
async function isDesktopUpdateDue(): Promise<boolean> {
  if (await commands.isAppimage()) return false;
  return isUpdateCheckDue(localStorage.getItem(LAST_CHECK_KEY), new Date());
}

/**
 * Ao abrir o app, dispara uma vez a mesma atualização do botão, assim que a tela estiver livre.
 *
 * - Android: o yt-dlp que vem no APK é o da youtubedl-android, com meses de atraso, e o
 *   YouTube recusa o download no meio (403) até ele ser atualizado. Na primeira abertura
 *   sempre atualiza; depois, só a cada 90 dias parado.
 * - Windows: procura na primeira abertura e depois uma vez por semana. Se falhar (sem
 *   internet), o aviso fica só no log e ele tenta de novo na próxima abertura.
 */
export function useAutoUpdateYtDlp(busy: boolean, updateYtDlp: (quiet: boolean) => Promise<boolean>) {
  const platform = usePlatform();
  const { data: due } = useQuery({
    queryKey: ["ytdlp-update-due", platform],
    enabled: platform !== undefined,
    retry: false,
    staleTime: Number.POSITIVE_INFINITY,
    refetchOnWindowFocus: false,
    queryFn: () => (platform === "android" ? isAndroidUpdateDue() : isDesktopUpdateDue()),
  });
  const fired = useRef(false);

  useEffect(() => {
    if (!due || busy || fired.current) return;
    fired.current = true;
    const desktop = platform === "desktop";
    async function update() {
      const ok = await updateYtDlp(desktop);
      if (ok && desktop) localStorage.setItem(LAST_CHECK_KEY, new Date().toISOString());
    }
    void update();
  }, [due, busy, platform, updateYtDlp]);
}
