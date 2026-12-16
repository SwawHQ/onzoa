# Onzoa <img src="./onzoa.svg" alt="" width="23">


Myriad tools, born of humanity.<br>
Filesystem-based tool fabric for humans and AI.

[中文](README.zh-CN.md)

## The tool library

Once you’ve written or downloaded a tool, its release goes here.

`data/admin/modules/<Publisher>/<Group>/<Module>/<PlatformTargetId>/<Version>/`

Onzoa expects tools to run from the command line without prompting for input. We also plan to standardize a few environment variables and arguments so you can specify, for instance, how to format logs and where to save them.

## A home for each user

Let’s create a user called `user1`.

```powershell
data/admin.exe core/admin/user/create user1
```

Here’s what you get.

- `data/user1.exe` — the user’s own command-line entry point
- `data/user1/` — a home for the user’s data
- `data/user1/map/core/` — a copy of the admin’s built-in skill map. From here on, the two copies can change independently.

## Skill maps

Name a way to use a tool, and you have a skill. Arrange skills in a directory tree, and you have a skill map.

Here’s where two skills live in the built-in [`core`](data/admin/map/core/) map.

```text
map/
└── core/
    ├── admin/
    │   └── user/
    │       └── create/
    │           └── skill.toml
    └── helloworld/
        └── skill.toml
```

Each skill has a `skill.toml` file that says which tool to run and which arguments to pass every time. Here’s the one for [`core/helloworld`](data/admin/map/core/helloworld/skill.toml).

```toml
schema = "swaw.harness.skill/v2"
module = "swaw/templates/helloworld"
version = "1.*"
executable = "helloworld.exe"
arguments = []
```

## Run a skill

```powershell
# Browse the built-in skill map
data/user1.exe core/.help 4 --language en

# Say hello. Prints Hello, Onzoa!
data/user1.exe core/helloworld Onzoa
```

## Run a branch of a skill map (planned)

```powershell
# Follow the declared execution order
data/user1.exe office/invoice/.tree

# Run descendants only after their parent skill succeeds
data/user1.exe office/invoice/.tree.parent-success

# Ignore ordering imposed by the directory tree
data/user1.exe office/invoice/.tree.no-structure
```

## Run skills from the web (planned)

Onzoa will turn the directory tree into a web interface with Miller columns. You’ll be able to browse the map one column at a time and run a single skill or a whole branch.

## From solving a problem once to knowing how to solve it again

We often speak of programming languages as either interpreted or compiled.

Here’s how an AI agent typically works today.

You write a prompt → The agent gathers context, plans the steps, writes code and calls tools → Job done.

Often, we haven’t even saved the prompt. When the same job comes around again, the agent goes through it all over again. Gather context, plan the steps, write code… It feels a lot like running an interpreted program.

We wouldn’t do that to a person, would we? (Think of the tokens…)

Once the job is done, why not take the way we gathered context, the steps we worked out and the code we wrote, and turn them into a tool or a workflow?

Next time around, it’s as simple as this.

Run the tool or workflow → Job done.

Or let the agent lend a hand.

You write a prompt → The agent works out what you mean and finds the right tool or workflow → Run it → Job done.

The agent steps in wherever judgment is needed. In a sense, we’ve compiled the prompt into a tool or workflow we can run again and again.

That gives agents another way to work, and people more tools they can use directly.

## Building up digital experience (planned)

Each run gets a directory of its own, such as `data/user1/runs/<RunId>/`. We’d like to keep a full record there, from the arguments, prompts and package versions to the conversations with the model and the results.

People and agents could then trace a problem, replay a run, or walk through it visually. Over time, those runs could add up to experience both can draw on.

## The cycle

The **On** in Onzoa is the *on* in *switch on*. **Zoa** means living things.

We imagine Onzoa going to sleep when the job is done. The next time someone calls on it, it wakes up with all the tools, skills and experience it’s gathered along the way… ready to take on a new problem.

It doesn’t have to stay awake to keep growing.

The future is not agents that work. It’s digital beings that continue.

## Where things stand

On Windows, you can already create users, browse the built-in skill map, run individual skills and inspect run records.

We’re planning support for custom skill maps, workflows and a web interface. One question we’d like to explore is how people and AI can learn from each run and keep improving their skills.
