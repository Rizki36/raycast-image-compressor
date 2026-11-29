import {
  Action,
  ActionPanel,
  closeMainWindow,
  environment,
  getFrontmostApplication,
  Icon,
  List,
  PopToRootType,
  showHUD,
  showToast,
  Toast,
} from "@raycast/api";
import { execFile, spawn } from "node:child_process";
import { basename, join } from "node:path";
import { createInterface } from "node:readline";
import { promisify } from "node:util";
import { useEffect, useRef, useState } from "react";

const helper = join(environment.assetsPath, "image-helper");
const presets = {
  balanced: { title: "Balanced", detail: "75%", icon: Icon.CircleProgress50 },
  high: { title: "High Quality", detail: "90%", icon: Icon.Stars },
  small: { title: "Small File", detail: "60%", icon: Icon.MinusCircle },
};
type Variant = {
  id: keyof typeof presets;
  width: number;
  height: number;
  format: string;
  original: boolean;
  bytes: number;
};
type Preview = { bytes: number; variants: Variant[] };
type Screenshot = { path: string; capturedAt: number };
type ImageSource = {
  status: "ready";
  session: ReturnType<typeof startSession>;
  preview: Preview;
  screenshot?: Screenshot;
};
type SourceState =
  | ImageSource
  | { status: "loading" | "empty" }
  | { status: "error"; message: string };

const byteCount = new Intl.NumberFormat("en-US", {
  style: "unit",
  unit: "byte",
  unitDisplay: "long",
});

function size(bytes: number) {
  return new Intl.NumberFormat("en-US", {
    style: "unit",
    unit:
      bytes >= 1_000_000 ? "megabyte" : bytes >= 1_000 ? "kilobyte" : "byte",
    maximumFractionDigits: 2,
  }).format(
    bytes / (bytes >= 1_000_000 ? 1_000_000 : bytes >= 1_000 ? 1_000 : 1),
  );
}

const stoppedMessage = "The image helper stopped. Reopen the command.";

function startHelper(args: string[]) {
  const child = spawn(helper, args);
  const lines = createInterface({ input: child.stdout })[
    Symbol.asyncIterator
  ]();
  let failure = "";
  child.stderr.setEncoding("utf8").on("data", (message) => {
    failure += message;
  });
  child.stdin.on("error", (error) => {
    failure = error.message;
  });
  const ended = new Promise<number | null>((resolve) => {
    child.on("error", (error) => {
      failure = error.message;
    });
    child.once("close", resolve);
  });
  return {
    async nextLine() {
      const line = await lines.next();
      if (!line.done) return line.value;
      if ((await ended) !== 0)
        throw new Error(failure.trim() || stoppedMessage);
    },
    write: (input: string) => child.stdin.end(input + "\n"),
    dispose: () => child.kill(),
  };
}

function startSession(screenshot?: Screenshot) {
  const process = startHelper(
    screenshot ? ["preview", "screenshot", screenshot.path] : ["preview"],
  );
  async function next<T>(): Promise<T> {
    const line = await process.nextLine();
    if (line === undefined) throw new Error(stoppedMessage);
    return JSON.parse(line) as T;
  }
  return {
    preview: next<Preview>(),
    async copy(id: Variant["id"]) {
      process.write(id);
      return next<number>();
    },
    dispose: process.dispose,
  };
}

export default function CompressClipboardImage() {
  const target = useRef<Promise<string | undefined> | null>(null);
  const pending = useRef(false);
  const [clipboard, setClipboard] = useState<SourceState>({
    status: "loading",
  });
  const [screenshot, setScreenshot] = useState<SourceState>({
    status: "loading",
  });

  useEffect(() => {
    let active = true;
    target.current = getFrontmostApplication()
      .then((app) => app.path)
      .catch(() => undefined);
    const clipboardSession = startSession();
    clipboardSession.preview
      .then((preview) => {
        if (active) {
          setClipboard(
            preview.variants.length
              ? { status: "ready", preview, session: clipboardSession }
              : { status: "empty" },
          );
        }
      })
      .catch((reason: Error) => {
        if (active) setClipboard({ status: "error", message: reason.message });
      });

    const watcher = startHelper(["watch-screenshot"]);
    let displayedSession: ReturnType<typeof startSession> | undefined;
    let loadingSession: ReturnType<typeof startSession> | undefined;
    function screenshotError(reason: unknown) {
      if (active) {
        const message =
          reason instanceof Error ? reason.message : stoppedMessage;
        setScreenshot((source) =>
          source.status === "ready" ? source : { status: "error", message },
        );
      }
    }
    async function loadScreenshots() {
      for (
        let line = await watcher.nextLine();
        active && line !== undefined;
        line = await watcher.nextLine()
      ) {
        if (pending.current) continue;
        const screenshot = JSON.parse(line) as Screenshot | null;
        if (!screenshot) {
          displayedSession?.dispose();
          displayedSession = undefined;
          setScreenshot({ status: "empty" });
          continue;
        }

        const session = startSession(screenshot);
        loadingSession = session;
        try {
          const preview = await session.preview;
          if (active && !pending.current) {
            displayedSession?.dispose();
            displayedSession = session;
            setScreenshot({ status: "ready", preview, session, screenshot });
          } else {
            session.dispose();
          }
        } catch (reason) {
          session.dispose();
          screenshotError(reason);
        } finally {
          loadingSession = undefined;
        }
      }
      if (active) {
        setScreenshot((source) =>
          source.status === "loading" ? { status: "empty" } : source,
        );
      }
    }
    void loadScreenshots().catch(screenshotError);

    return () => {
      active = false;
      watcher.dispose();
      clipboardSession.dispose();
      displayedSession?.dispose();
      loadingSession?.dispose();
    };
  }, []);

  async function select(source: ImageSource, variant: Variant) {
    if (pending.current) return;
    pending.current = true;
    let copied = false;
    try {
      const path = await target.current;
      const revision = await source.session.copy(variant.id);
      copied = true;
      await closeMainWindow({ popToRootType: PopToRootType.Suspended });
      if (path)
        await promisify(execFile)(helper, ["paste", path, String(revision)]);
      await showHUD(
        path
          ? "Image copied to the clipboard"
          : "Image copied to the clipboard. Paste with ⌘V.",
        {
          popToRootType: PopToRootType.Immediate,
        },
      );
    } catch (reason) {
      if (copied) {
        const message = (reason as { stderr?: string }).stderr?.trim();
        await showHUD(
          message || "Image copied to the clipboard. Paste with ⌘V.",
          { popToRootType: PopToRootType.Immediate },
        );
      } else {
        const message =
          reason instanceof Error ? reason.message : "Reopen the command.";
        const setSource = source.screenshot ? setScreenshot : setClipboard;
        setSource((current) =>
          current.status === "ready" && current.session === source.session
            ? { status: "error", message }
            : current,
        );
        await showToast({
          style: Toast.Style.Failure,
          title: "Could Not Copy Image",
          message,
        });
      }
    } finally {
      pending.current = false;
    }
  }

  const sources = [screenshot, clipboard];
  const images = sources.filter((source) => source.status === "ready");
  const isLoading = sources.some((source) => source.status === "loading");
  const error = sources.find((source) => source.status === "error")?.message;

  return (
    <List
      isLoading={isLoading}
      searchBarPlaceholder="Choose a compression preset…"
    >
      {images.map((source) => {
        const capture = source.screenshot;
        const id = capture
          ? `${capture.path}:${capture.capturedAt}`
          : "clipboard";
        const title = capture ? "Latest Screenshot" : "Clipboard Image";
        const fileName = capture ? `${basename(capture.path)} · ` : "";
        return (
          <List.Section
            key={id}
            title={title}
            subtitle={`${fileName}${size(source.preview.bytes)}`}
          >
            {source.preview.variants.map((variant) => (
              <List.Item
                key={variant.id}
                id={`${id}:${variant.id}`}
                title={presets[variant.id].title}
                icon={presets[variant.id].icon}
                subtitle={`${variant.original ? "Use original image" : presets[variant.id].detail} · ${variant.format} · ${variant.width} × ${variant.height}`}
                accessories={[
                  {
                    text: size(variant.bytes),
                    tooltip: byteCount.format(variant.bytes),
                  },
                ]}
                actions={
                  <ActionPanel>
                    <Action
                      title="Paste Image"
                      icon={Icon.Clipboard}
                      onAction={() => select(source, variant)}
                    />
                  </ActionPanel>
                }
              />
            ))}
          </List.Section>
        );
      })}
      {!images.length && !isLoading && error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Could Not Process Image"
          description={error}
        />
      ) : !images.length && !isLoading ? (
        <List.EmptyView
          icon={Icon.Image}
          title="No Recent Screenshot or Clipboard Image"
          description="Take a screenshot with ⇧⌘4 or copy an image, then reopen this command. Screenshots from the last 5 minutes are checked in the Save to folder under ⇧⌘5 → Options."
        />
      ) : null}
    </List>
  );
}
