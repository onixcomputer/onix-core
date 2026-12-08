{
  programs.neovim = {
    enable = true;
    viAlias = true;
    vimAlias = true;
    defaultEditor = false;
    withRuby = false;
    withPython3 = false;
    initLua = ''
      if (vim.env.REX_SESSION and vim.env.REX_SESSION ~= "") or (vim.env.REX_BLOCK and vim.env.REX_BLOCK ~= "") then
        if vim.g.clipboard == nil then
          local ok, osc52 = pcall(require, "vim.ui.clipboard.osc52")
          local osc52_copy = ok and {
            ["+"] = osc52.copy("+"),
            ["*"] = osc52.copy("*"),
          } or nil

          local function has_wayland()
            return vim.env.WAYLAND_DISPLAY and vim.env.WAYLAND_DISPLAY ~= ""
          end

          local function copy_for(reg)
            return function(lines, regtype)
              local payload = table.concat(lines, "\n")
              if has_wayland() and vim.fn.executable("wl-copy") == 1 then
                local cmd = reg == "*" and { "wl-copy", "--primary", "--type", "text/plain" }
                  or { "wl-copy", "--type", "text/plain" }
                vim.fn.system(cmd, payload)
              elseif vim.fn.executable("pbcopy") == 1 then
                vim.fn.system({ "pbcopy" }, payload)
              end

              if osc52_copy and #payload <= 102400 then
                osc52_copy[reg](lines, regtype)
              end
            end
          end

          local function paste_for(reg)
            return function()
              if has_wayland() and vim.fn.executable("wl-paste") == 1 then
                local cmd = reg == "*" and { "wl-paste", "--no-newline", "--primary" }
                  or { "wl-paste", "--no-newline" }
                local out = vim.fn.system(cmd)
                if vim.v.shell_error == 0 then
                  return { vim.split(out, "\n", { plain = true }), "v" }
                end
              elseif vim.fn.executable("pbpaste") == 1 then
                local out = vim.fn.system({ "pbpaste" })
                if vim.v.shell_error == 0 then
                  return { vim.split(out, "\n", { plain = true }), "v" }
                end
              end

              return { vim.fn.split(vim.fn.getreg(""), "\n", true), vim.fn.getregtype("") }
            end
          end

          vim.g.clipboard = {
            name = "Rex Hybrid (Native + Bounded OSC 52)",
            copy = {
              ["+"] = copy_for("+"),
              ["*"] = copy_for("*"),
            },
            paste = {
              ["+"] = paste_for("+"),
              ["*"] = paste_for("*"),
            },
          }
        end
      end
    '';
  };
}
