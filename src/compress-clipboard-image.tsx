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
import { join } from "node:path";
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

function startSession() {
  const child = spawn(helper, ["preview"]);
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
  const ended = new Promise<void>((resolve) => {
    child.on("error", (error) => {
      failure = error.message;
    });
    child.once("close", () => resolve());
  });
  async function next<T>(): Promise<T> {
    const line = await lines.next();
    if (line.done) {
      await ended;
      throw new Error(
        failure.trim() || "The image helper stopped. Reopen the command.",
      );
    }
    return JSON.parse(line.value) as T;
  }
  return {
    preview: next<Preview>(),
    async copy(id: Variant["id"]) {
      child.stdin.end(id + "\n");
      return next<number>();
    },
    dispose: () => {
      child.kill();
    },
  };
}

export default function CompressClipboardImage() {
  const session = useRef<ReturnType<typeof startSession> | null>(null);
  const target = useRef<Promise<string | undefined> | null>(null);
  const pending = useRef(false);
  const [preview, setPreview] = useState<Preview>();
  const [error, setError] = useState("");

  useEffect(() => {
    let active = true;
    target.current = getFrontmostApplication()
      .then((app) => app.path)
      .catch(() => undefined);
    const current = startSession();
    session.current = current;
    current.preview
      .then((value) => {
        if (active) setPreview(value);
      })
      .catch((reason: Error) => {
        if (active) setError(reason.message);
      });
    return () => {
      active = false;
      current.dispose();
    };
  }, []);

  async function select(variant: Variant) {
    if (!session.current || pending.current) return;
    pending.current = true;
    let copied = false;
    try {
      const path = await target.current;
      const revision = await session.current.copy(variant.id);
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
        setError(message);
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

  return (
    <List
      isLoading={!preview && !error}
      searchBarPlaceholder="Choose a compression preset…"
    >
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Could Not Process Image"
          description={error}
        />
      ) : preview?.variants.length ? (
        <List.Section title={`Original image · ${size(preview.bytes)}`}>
          {preview.variants.map((variant) => (
            <List.Item
              key={variant.id}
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
                    onAction={() => select(variant)}
                  />
                </ActionPanel>
              }
            />
          ))}
        </List.Section>
      ) : preview ? (
        <List.EmptyView
          icon={Icon.Image}
          title="Copy an Image First"
          description="Press ⌃⇧⌘4 to copy a screenshot, or copy one PNG or JPEG file in Finder. Then reopen this command."
        />
      ) : null}
    </List>
  );
}
