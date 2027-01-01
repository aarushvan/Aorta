# aorta.nbexec

Native notebook kernel selection and cell execution engine. All state is plain
owned data (`std.Storable`), so `KernelRegistry` and `NotebookSession` can live
inside the app's `S` struct. The module only plans argv arrays and interprets
captured process output; it never spawns a process itself.

## Kernel discovery and selection

`parse_kernelspec_json(name, path, json_text)` parses a standard Jupyter
`kernel.json` (`display_name`, `language`, `argv`, `env`, `interrupt_mode`).
`argv` must be a non-empty string array starting with a valid executable, `env`
is stored as ordered `KEY=VALUE` entries, and `interrupt_mode` defaults to
`"signal"` (the only other accepted value is `"message"`). Malformed JSON,
wrong field types, empty names and invalid executables return `NbExecError`.

Built-in presets cover `python3`, `node`, `deno`, `blood` and `sh`
(`preset_kernels()`, `preset_kernel(name)`). `select_kernel_for_notebook(nb_language,
nb_kernelspec_name)` prefers a recognized kernelspec name and otherwise matches
the notebook language or one of its common aliases, returning `.None` when
nothing matches. `KernelRegistry` stores specs by case-insensitive name with
`register`, `find`, `find_by_language`, `remove`, `names` and `specs`.

## Session queue and lifecycle

`NotebookSession` tracks `KernelState` (`Idle`, `Starting`, `Busy`, `Dead`,
`Restarting`), per-cell `CellExecState` (`Idle`, `Queued`, `Running`,
`Succeeded`, `Failed`, `Cancelled`), a FIFO queue and a monotonic execution
counter. Attach a kernel with `with_kernel`/`attach_kernel`, run
`start_kernel` then `kernel_ready`, and drive cells with `enqueue_cell`,
`enqueue_all`, `next_queued`, `start_cell` (increments and assigns
`execution_count`), and `finish_cell` (marks `.Succeeded` or `.Failed` from the
result). `interrupt()` cancels the running cell while keeping queued work;
`restart()` resets the execution counter to 0, clears the queue and resets every
cell to `.Idle`, keeping the attached spec. `mark_dead()` marks the kernel dead
and cancels the running cell.

## Runner plan and output capture

`build_cell_exec_argv(spec, code_path_or_inline)` produces a safe element-wise
argv: no shell parsing occurs, `{code}` and `{connection_file}` placeholders are
replaced inside each element, and a non-empty code argument is appended as one
element when no placeholder exists. Empty or invalid executables, NUL bytes and
invalid code are refused.

`parse_execution_output(stdout, stderr, exit_code)` turns captured streams into
`CellExecOutput` records (`StreamOutput`, `DisplayData`, `ExecuteResult`,
`ErrorOutput`):

- stdout lines of the form `__AORTA_MIME__:<mime>:<payload>` become
  `DisplayData` for `text/html`, `image/svg+xml`, `image/png` and
  `application/json`; `__AORTA_RESULT__:<mime>:<payload>` becomes
  `ExecuteResult` (the same rich MIME types plus `text/plain`). Remaining stdout
  stays ordered `StreamOutput` text.
- stderr is parsed for Python tracebacks (`Traceback (most recent call last):`)
  and Node error headers with stack frames, yielding `ErrorOutput` with `ename`,
  `evalue` and traceback lines; text before a traceback stays a stderr stream.
- A non-zero exit without a recognizable traceback yields a
  `CellExecutionError` record. `success` is true only when the exit code is 0
  and no error record was produced.

`CellOutput.to_notebook(o)` and `CellExecOutput.notebook_outputs(o)` convert the
records into `aorta.notebook.Output` values ready for `Notebook.set_outputs`.
