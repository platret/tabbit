/**
 * /models/: "Pick a model. It runs on your Mac."
 * The table must match Tabbit/Inference/ModelCatalog.swift (names, Q4_K_M file sizes) and README "Models": update the
 * three together. Sizes are the catalog's bytes in decimal GB, rounded to one place, as the README prints them.
 * Other sources: README "Ollama and LM Studio" and FAQ "Will it slow down my Mac?"; ModelsPage.swift (Refresh,
 * Show in Finder, Check Connection); AppleIntelligenceBackend.swift; GeneralPage.swift (up to 3 words for Apple
 * Intelligence, Ollama and LM Studio; suggestion length up to a sentence); Preferences.swift (6 by default);
 * release notes 0.3.1; OnboardingSteps.swift (BrainContent: the first launch offers one model to download). MLX is
 * "coming soon" in the app, so it is not mentioned here.
 */
import { DocPage, DocTable } from "./DocPage";

const MODELS: [string, string, string][] = [
  ["Gemma 4 E2B Base · Recommended", "3.4 GB", "The best suggestions for its size, on any Apple silicon Mac."],
  ["Gemma 4 E4B Base", "5.3 GB", "Slightly better suggestions, needs more memory."],
  ["Gemma 4 E2B", "3.1 GB", "Suggests and rewrites. Rewrite uses it next to a Base model."],
  ["Gemma 4 E4B", "5.0 GB", "Suggests and rewrites, needs more memory."],
  ["Gemma 3 4B", "2.5 GB", "A solid all-rounder."],
  ["Gemma 3 1B", "0.8 GB", "Smallest and fastest. Good for 8 GB Macs."],
  ["Qwen 3 4B", "2.5 GB", ""],
  ["Qwen 3 1.7B", "1.1 GB", ""],
  ["Llama 3.1 8B", "4.9 GB", "Largest. Best on Macs with 16 GB or more."],
];

export function ModelsPage() {
  return (
    <DocPage
      label="Models"
      title={
        <>
          <span className="doc__line">Pick a model.</span> <span className="doc__line">It runs on your Mac.</span>
        </>
      }
      lead="Tabbit needs a language model to suggest the next words, and every option here runs on your Mac. On first launch it offers to download the recommended one, and you can switch any time in Settings → Models."
    >
      <h2>Models Tabbit can download</h2>
      <DocTable caption="Models Tabbit can download, with their download sizes" head={["Model", "Download", "Good to know"]} rows={MODELS} />
      <p>
        These are Q4_K_M GGUF files from Hugging Face, run with llama.cpp. The models are not part of Tabbit: they come with their own licences and terms
        of use.
      </p>
      <p>
        The two Base models only continue text. That makes their suggestions better, but they can&rsquo;t follow an instruction, so Rewrite uses a second
        model: one of the others if you downloaded one, or Apple Intelligence. It loads when you open the rewrite panel and is freed a few minutes later.
        To pick that model yourself, use the Rewrite menu in Settings → Models.
      </p>

      <h2>Which one to start with</h2>
      <p>
        Gemma 4 E2B Base. It needs about as much memory as its 3.4 GB download, and it only works while you type. If memory is tight, pick Gemma 3 1B or Apple
        Intelligence.
      </p>

      <h2>Your own GGUF file</h2>
      <p>
        Already have a model file? Copy any <code>.gguf</code> file into the models folder (Settings → Models → Show in Finder) and press Refresh. Tabbit
        lists it next to the others.
      </p>

      <h2>Apple Intelligence</h2>
      <p>
        On macOS 26 or later, on a Mac where Apple Intelligence is turned on, Tabbit can use Apple&rsquo;s on-device model. There is nothing for Tabbit to download.
        It suggests up to 3 words at a time.
      </p>

      <h2>Ollama and LM Studio</h2>
      <p>
        Already run a model in Ollama or LM Studio? Its models show up in the Suggestions and Rewrite menus in Settings → Models. If they don&rsquo;t,
        press Check Connection further down.
      </p>
      <ul>
        <li>
          <strong>Ollama</strong> is found at <code>http://localhost:11434</code>. Open the Ollama app (or run <code>ollama serve</code>) and download a
          model first, for example <code>ollama pull llama3.2</code>.
        </li>
        <li>
          <strong>LM Studio</strong> is found at <code>http://localhost:1234</code>. Turn on the server in LM Studio&rsquo;s Developer tab and load a
          model.
        </li>
      </ul>
      <p>
        You can change the port, but the address has to be this Mac. Tabbit hides and refuses Ollama&rsquo;s cloud models. Base models and small instruct
        models work best, because Tabbit sends the text as a plain prompt, without a chat template. With these apps, Tabbit suggests up to 3 words at a
        time. More on the <a href="/privacy/">privacy page</a>.
      </p>

      <h2>What you need</h2>
      <p>A Mac with Apple silicon (M1 or later) and macOS 14 Sonoma or later. After the download, everything runs offline.</p>

      <h2>How long suggestions are</h2>
      <p>
        Up to 6 words by default. In Settings → General → Suggestion length you can pick fewer, or let Tabbit finish the sentence. It stops
        early where the model gets too unsure. Longer suggestions save more typing, but more of their words are wrong.
      </p>
    </DocPage>
  );
}
