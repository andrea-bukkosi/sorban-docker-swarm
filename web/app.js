"use strict";

const form = document.querySelector("#create");
const titleInput = document.querySelector("#title");
const addButton = form.querySelector("button");
const taskList = document.querySelector("#tasks");
const statusMessage = document.querySelector("#status");
const errorMessage = document.querySelector("#error");
const retryButton = document.querySelector("#retry");
const filters = [...document.querySelectorAll("[data-filter]")];
let tasks = null;
let currentFilter = "all";

async function request(path, method = "GET", data = null) {
  const options = { method };
  if (data !== null) {
    options.headers = { "Content-Type": "application/json" };
    options.body = JSON.stringify(data);
  }
  const response = await fetch(path, options);
  if (!response.ok) {
    const body = await response.json().catch(() => ({}));
    throw new Error(body.error || "A kérés sikertelen. Próbáld újra!");
  }
  return response.json();
}

function showError(message = "") {
  errorMessage.textContent = message;
  errorMessage.hidden = !message;
}

function render() {
  const completed = tasks.filter(task => task.done).length;
  document.querySelector("#total").textContent = tasks.length;
  document.querySelector("#open").textContent = tasks.length - completed;
  document.querySelector("#done").textContent = completed;

  const visible = tasks.filter(task => currentFilter === "all" || task.done === (currentFilter === "done"));
  const activeTask = document.activeElement?.dataset.taskId;
  taskList.replaceChildren(...visible.map(createRow));
  if (activeTask) {
    const checkbox = [...taskList.querySelectorAll("input")].find(input => input.dataset.taskId === activeTask);
    (checkbox || filters.find(button => button.dataset.filter === currentFilter)).focus();
  }
  statusMessage.hidden = visible.length > 0;
  statusMessage.textContent = tasks.length
    ? "Ebben a nézetben nincs feladat."
    : "A lista üres. Adj hozzá egy feladatot!";
}

function createRow(task) {
  const row = document.createElement("li");
  row.className = "task";
  const label = document.createElement("label");
  const checkbox = document.createElement("input");
  checkbox.type = "checkbox";
  checkbox.checked = task.done;
  checkbox.dataset.taskId = String(task.id);
  const title = document.createElement("span");
  title.textContent = task.title;

  checkbox.addEventListener("change", async () => {
    showError();
    checkbox.disabled = true;
    try {
      const updated = await request(`/api/tasks/${task.id}`, "PATCH", { done: checkbox.checked });
      tasks = tasks.map(item => item.id === task.id ? updated : item);
      if (checkbox.isConnected && document.activeElement === document.body) {
        checkbox.disabled = false;
        checkbox.focus();
      }
      render();
    } catch (error) {
      checkbox.checked = task.done;
      checkbox.disabled = false;
      showError(error.message);
    }
  });
  label.append(checkbox, title);
  row.append(label);
  return row;
}

async function loadTasks() {
  addButton.disabled = true;
  retryButton.hidden = true;
  statusMessage.hidden = false;
  statusMessage.textContent = "Betöltés…";
  showError();
  try {
    ({ tasks } = await request("/api/tasks"));
    render();
    addButton.disabled = false;
  } catch {
    statusMessage.textContent = "A feladatok nem tölthetők be.";
    retryButton.hidden = false;
  }
}

form.addEventListener("submit", async event => {
  event.preventDefault();
  if (!tasks || addButton.disabled) return;
  const title = titleInput.value.trim();
  if (!title) {
    showError("Írd be a feladat nevét!");
    return;
  }
  showError();
  addButton.disabled = true;
  titleInput.readOnly = true;
  try {
    const task = await request("/api/tasks", "POST", { title });
    tasks.unshift(task);
    titleInput.value = "";
    setFilter("all");
  } catch (error) {
    showError(error.message);
  } finally {
    addButton.disabled = false;
    titleInput.readOnly = false;
    titleInput.focus();
  }
});

function setFilter(filter) {
  currentFilter = filter;
  for (const button of filters) {
    button.setAttribute("aria-pressed", String(button.dataset.filter === filter));
  }
  if (tasks) render();
}

filters.forEach(button => button.addEventListener("click", () => setFilter(button.dataset.filter)));
retryButton.addEventListener("click", loadTasks);
loadTasks();
