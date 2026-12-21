# Release notes template

Write for someone deciding whether to install or upgrade. Use plain language and verified links for this project. Copy the Markdown below, replace the prompts and omit empty sections. For a small fix, one sentence can be enough. For the changelog, verify the repository, previous release tag and planned version before opening the PR. Omit the link if there is no previous tag. The comparison becomes available after tagging.

~~~markdown
{Lead with the main change and who benefits. For a first release, explain what the product does.}

### Before you upgrade

- {Who is affected by a breaking change or compatibility limit? Give the action to take and link to migration steps if available.}

### Getting started

{For a first release, give the first action and a link to setup.}

### What's new

- **{Capability}** — {What can users do now?}

### Improvements

- {What familiar task is easier or faster?}

### Bug fixes

- {What went wrong for users and what happens now?}

[Full changelog](https://github.com/{owner}/{repo}/compare/{previous-tag}...{version})
~~~
