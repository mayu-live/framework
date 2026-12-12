import { afterEach, describe, expect, it } from "vitest";
import { setAttribute } from "./attributes";

describe("select values", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  function select() {
    document.body.innerHTML = `<form><select>
      <option value="24" selected>24</option>
      <option value="48">48</option>
      <option value="96">96</option>
    </select></form>`;
    return document.querySelector("select")!;
  }

  it("selects the option with the value", () => {
    const element = select();
    setAttribute(element, "value", "48");
    expect(element.value).toBe("48");
    expect(element.hasAttribute("value")).toBe(false);
  });

  it("replaces what the user chose and the default of the form", () => {
    const element = select();
    element.value = "96";
    setAttribute(element, "value", "48");
    expect(element.value).toBe("48");

    element.value = "24";
    document.querySelector("form")!.reset();
    expect(element.value).toBe("48");
  });
});
